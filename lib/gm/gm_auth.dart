// Goldenmonkey: inloggning mot EPG-hubben med enhetskod (Device Flow), samma som
// i Vesper GM. Moonfins egen inloggning (Polyfin) berörs inte.
//
//   Appen ber hubben om en kod (/device/code), visar den och frågar sedan
//   /device/token tills kontots ägare har godkänt enheten på
//   epg.goldenmonkey.tv/aktivera. Svaret är en enhetstoken som sparas i
//   flutter_secure_storage och aldrig i inställningar, loggar eller backup.
//   Alla anrop till hubben går sedan som <hubb>/app/<väg> med
//   Authorization: Bearer; spelaren får en kortlivad biljett (GmHub.playUrl).
//
//   401 från hubben: token är borttagen eller spärrad -> den raderas och
//   inloggningsskärmen visas. 403 account_expired / account_disabled: kontot
//   har gått ut eller spärrats -> egen skärm, token behålls.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'gm_hub.dart';
import 'gm_region.dart';

/// Anrop till hubben: enhetens token går som Authorization: Bearer på
/// appens vägar (/app/...), aldrig i adressen.
final http.Client gmHttp = _GmClient();

class _GmClient extends http.BaseClient {
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final token = GmAuth._token;
    if (token != null && request.url.path.startsWith('/app/')) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    return _inner.send(request);
  }
}

enum GmAuthState { unknown, signedOut, signedIn, expired, disabled }

class GmDeviceCode {
  const GmDeviceCode(
      {required this.deviceCode,
      required this.userCode,
      required this.uri,
      required this.uriComplete,
      required this.expires,
      required this.interval});
  final String deviceCode;
  final String userCode;
  final String uri;
  final String uriComplete;
  final DateTime expires;
  final Duration interval;
}

/// Svar på en fråga till /device/token.
enum GmPoll { pending, slowDown, expired, denied, done, offline }

class GmAuth {
  GmAuth._();

  static const _key = 'gm_device_token';
  static const _storage = FlutterSecureStorage();

  static final state = ValueNotifier<GmAuthState>(GmAuthState.unknown);

  /// Ändras när kontouppgifterna (namn, giltig till) har lästs om.
  static final info = ValueNotifier<int>(0);

  static String? _token;
  static Future<void>? _init;
  static String account = '';
  static String deviceName = '';
  static String list = '';

  /// Kontots sista dag (null = tills vidare) och dagar kvar.
  static DateTime? expires;
  static int? daysLeft;

  static bool get signedIn => _token != null;

  /// Banner de sista sju dagarna: "Kontot går ut om X dagar".
  static String? get expiryBanner {
    final d = daysLeft;
    if (state.value != GmAuthState.signedIn || d == null || d > 7) return null;
    if (d <= 0) return 'Kontot går ut i dag';
    return 'Kontot går ut om $d ${d == 1 ? 'dag' : 'dagar'}';
  }

  /// Läser token från säker lagring, en gång. Alla hubbanrop väntar på den.
  static Future<void> init() => _init ??= _read();

  static Future<void> _read() async {
    try {
      _token = await _storage.read(key: _key);
    } catch (e) {
      debugPrint('GM: token gick inte att läsa (${e.runtimeType})');
      _token = null;
    }
    if (_token == null) {
      state.value = GmAuthState.signedOut;
      return;
    }
    state.value = GmAuthState.signedIn;
    unawaited(refresh());
  }

  /// Läser kontots uppgifter. Avgör också om kontot har gått ut.
  static Future<void> refresh() async {
    if (_token == null) return;
    try {
      final res = await gmHttp
          .get(Uri.parse('${await GmHub.base()}/enhet/me'))
          .timeout(const Duration(seconds: 10));
      if (!check(res) || res.statusCode != 200) return;
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      account = j['account'] as String? ?? '';
      list = j['list'] as String? ?? '';
      deviceName = (j['device'] as Map?)?['name'] as String? ?? '';
      expires = DateTime.tryParse(j['expires'] as String? ?? '');
      daysLeft = (j['days_left'] as num?)?.toInt();
      GmRegion.setAccount([
        for (final r in (j['regions'] as List? ?? const []))
          (r as Map)['code'] as String,
      ]);
      if (state.value != GmAuthState.signedIn) {
        state.value = GmAuthState.signedIn;
      }
      info.value++;
    } catch (e) {
      debugPrint('GM: kontot gick inte att läsa (${e.runtimeType})');
    }
  }

  /// Ser efter om hubben nekar: true = svaret går att använda.
  static bool check(http.Response res) {
    if (_token == null) return true;
    if (res.statusCode == 401) {
      unawaited(_forget());
      return false;
    }
    if (res.statusCode == 403) {
      String? error;
      try {
        error =
            (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['error'] as String?;
      } catch (_) {}
      if (error == 'account_expired') {
        state.value = GmAuthState.expired;
        return false;
      }
      if (error == 'account_disabled') {
        state.value = GmAuthState.disabled;
        return false;
      }
    }
    return true;
  }

  static Future<void> _forget() async {
    _token = null;
    GmHub.instance.reset();
    GmRegion.signedOut();
    account = deviceName = list = '';
    expires = null;
    daysLeft = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
    state.value = GmAuthState.signedOut;
  }

  /// Logga ut: enheten tas bort i hubben och token raderas här.
  static Future<void> signOut() async {
    if (_token != null) {
      try {
        await gmHttp
            .post(Uri.parse('${await GmHub.base()}/enhet/logout'))
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    await _forget();
  }

  // ---------- Enhetskod ----------
  static Future<GmDeviceCode?> requestCode({required bool tv}) async {
    try {
      final res = await gmHttp
          .post(Uri.parse('${await GmHub.origin()}/device/code'), body: {
        'device_type': tv ? 'tv' : 'mobile',
        'device_name': tv ? 'Moonfin GM (tv)' : 'Moonfin GM (mobil)',
      }).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return GmDeviceCode(
        deviceCode: j['device_code'] as String,
        userCode: j['user_code'] as String,
        uri: j['verification_uri'] as String,
        uriComplete: j['verification_uri_complete'] as String,
        expires: DateTime.now()
            .add(Duration(seconds: (j['expires_in'] as num?)?.toInt() ?? 600)),
        interval: Duration(seconds: (j['interval'] as num?)?.toInt() ?? 5),
      );
    } catch (e) {
      debugPrint('GM: ingen kod från hubben (${e.runtimeType})');
      return null;
    }
  }

  static Future<GmPoll> poll(GmDeviceCode code) async {
    try {
      final res = await gmHttp
          .post(Uri.parse('${await GmHub.origin()}/device/token'), body: {
        'device_code': code.deviceCode
      }).timeout(const Duration(seconds: 10));
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      if (res.statusCode == 200 && j['access_token'] is String) {
        _token = j['access_token'] as String;
        account = j['account'] as String? ?? '';
        deviceName = j['device_name'] as String? ?? '';
        await _storage.write(key: _key, value: _token);
        state.value = GmAuthState.signedIn;
        unawaited(refresh());
        return GmPoll.done;
      }
      return switch (j['error']) {
        'authorization_pending' => GmPoll.pending,
        'slow_down' => GmPoll.slowDown,
        'access_denied' => GmPoll.denied,
        'expired_token' => GmPoll.expired,
        _ => GmPoll.offline,
      };
    } catch (e) {
      return GmPoll.offline;
    }
  }
}
