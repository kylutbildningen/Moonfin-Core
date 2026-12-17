// Goldenmonkey: regioner (Sverige, Spanien).
//
//   Kontots regioner kommer från hubben (/enhet/me). Valet sparas per profil i
//   hubben, samma profiler som i Vesper GM: från början profilen med samma namn
//   som Polyfin-användaren, annars den första som inte är en barnprofil. Den
//   byts på sidan Konto. Med "Båda" väljer flikraden på Live-start och Tablå
//   vilket land som visas; sporten blandas.
//
//   Sveriges kanaler kommer som förut från Polyfin. Övriga regioner finns inte
//   där: deras kanaler och tablå hämtas från hubben (/enhet/kanaler) och spelas
//   direkt därifrån (gm_region_player.dart), utan arkiv.
//
//   Hubbens signal (/enhet/signal) gör att sidorna läses om direkt när kontots
//   regioner, kanallistan (kanaler, logotyper, kategorier) eller profilen
//   ändras, till exempel i Vesper GM. list_rev är kontots del och ett
//   versionsnummer per lista ("5d1575a77d4f-12.3"). När appen kommer tillbaka i
//   förgrunden frågar den direkt.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/repositories/user_repository.dart';
import 'gm_auth.dart';
import 'gm_hub.dart';

class GmLeague {
  const GmLeague(this.name, this.sport, this._match);
  final String name;
  final String sport;
  final String _match;

  bool has(GmSportEvent e) =>
      e.sport == sport && RegExp(_match, caseSensitive: false).hasMatch(e.league);
}

class GmHubProfile {
  const GmHubProfile(this.id, this.name, this.kids, this.region);
  final int id;
  final String name;
  final bool kids;

  /// SE, ES eller ALLA.
  final String region;
}

class GmHubProgram {
  const GmHubProgram(this.start, this.end, this.title, this.desc, this.image);
  final DateTime start;
  final DateTime end;
  final String title;
  final String desc;
  final String image;

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);
}

/// En kanal som spelas direkt från hubben.
class GmHubChannel {
  const GmHubChannel(this.number, this.token, this.name, this.logo, this.group, this.programs, [this.offAir = const []]);
  final int number;
  final String token;
  final String name;
  final String logo;

  /// När kanalen bara visar en platshållare, enligt hubben.
  final List<(DateTime, DateTime)> offAir;

  /// Gruppens namn utan landet framför.
  final String group;
  final List<GmHubProgram> programs;

  GmHubProgram? onAt(DateTime t) => programs.where((p) => p.isOnAt(t)).firstOrNull;
  GmHubProgram? after(DateTime t) => programs.where((p) => p.start.isAfter(t)).firstOrNull;
}

class GmRegion {
  GmRegion._();

  static const both = 'ALLA';
  static const _names = {'SE': 'Sverige', 'ES': 'Spanien', both: 'Båda'};
  static const _keyRegions = 'gm_regions';
  static const _keyChoice = 'gm_region_choice';
  static const _keyProfile = 'gm_profile_id';

  /// Kontots regioner, den första först.
  static List<String> account = const ['SE'];
  static List<GmHubProfile> profiles = const [];
  static GmHubProfile? profile;

  /// Räknas upp när sidorna ska läsas om: ny region, flik eller lista.
  static final changed = ValueNotifier<int>(0);

  static String _choice = 'SE';
  static String _tab = '';
  static Future<void>? _ready;

  static String name(String code) => _names[code] ?? code;

  /// Senast kända val från enheten; hubbens svar kommer strax efter.
  static Future<void> ready() => _ready ??= _read();

  static Future<void> _read() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_keyRegions);
    if (saved != null && saved.isNotEmpty) account = saved;
    _choice = prefs.getString(_keyChoice) ?? 'SE';
    unawaited(loadProfiles());
  }

  static void setAccount(List<String> regions) {
    if (regions.isEmpty || regions.join() == account.join()) return;
    account = regions;
    unawaited(SharedPreferences.getInstance().then((p) => p.setStringList(_keyRegions, regions)));
    reload();
  }

  /// Glömmer det hämtade och låter sidorna läsa om.
  static void reload() {
    _channels.clear();
    GmHub.instance.reset();
    changed.value++;
  }

  /// Kanallistan har en ny version: sidorna läser om, det gamla visas under tiden.
  static void listChanged() {
    final old = DateTime(2000);
    for (final k in _channels.keys.toList()) {
      _channels[k] = (old, _channels[k]!.$2);
    }
    GmHub.instance.markStale();
    changed.value++;
  }

  static void signedOut() {
    account = const ['SE'];
    profiles = const [];
    profile = null;
    _choice = 'SE';
    _channels.clear();
    unawaited(SharedPreferences.getInstance().then((p) async {
      for (final k in [_keyRegions, _keyChoice, _keyProfile]) {
        await p.remove(k);
      }
    }));
  }

  /// Valen i profilen: kontots regioner och Båda.
  static List<String> get choices => account.length > 1 ? [...account, both] : account;

  static String get choice => choices.contains(_choice)
      ? _choice
      : account.contains('SE')
          ? 'SE'
          : account.first;

  static bool get mixed => choice == both;

  /// Flikarna överst, tom utan "Båda".
  static List<String> get tabs => mixed ? account : const [];

  /// Landet som Live-start och Tablå visar.
  static String get current => !mixed
      ? choice
      : account.contains(_tab)
          ? _tab
          : account.first;

  static void pickTab(String code) {
    if (current == code) return;
    _tab = code;
    changed.value++;
  }

  static void _setProfiles(http.Response res, int? want) {
    if (!GmAuth.check(res) || res.statusCode != 200) {
      throw Exception('Hubben svarade ${res.statusCode}');
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    profiles = [
      for (final p in (j['profiles'] as List? ?? const []))
        GmHubProfile(((p as Map)['id'] as num).toInt(), p['name'] as String? ?? '', p['kids'] == true,
            p['region'] as String? ?? 'SE'),
    ];
    profile = pickProfile(profiles, want, _userName());
    final next = profile?.region ?? 'SE';
    final before = choice;
    _choice = next;
    unawaited(SharedPreferences.getInstance().then((p) => p.setString(_keyChoice, next)));
    GmAuth.info.value++;
    if (choice != before) changed.value++;
  }

  /// Den valda profilen, annars den som heter som användaren, annars den första vuxna.
  static GmHubProfile? pickProfile(List<GmHubProfile> all, int? saved, String user) =>
      all.where((p) => p.id == saved).firstOrNull ??
      all.where((p) => !p.kids && p.name.toLowerCase() == user.toLowerCase()).firstOrNull ??
      all.where((p) => !p.kids).firstOrNull ??
      all.firstOrNull;

  static String _userName() {
    if (!GetIt.instance.isRegistered<UserRepository>()) return '';
    return GetIt.instance<UserRepository>().currentUser?.name ?? '';
  }

  /// false = hubben svarade inte, det gamla gäller.
  static Future<bool> loadProfiles() async {
    await GmAuth.init();
    if (!GmAuth.signedIn) return false;
    try {
      final res = await gmHttp
          .get(Uri.parse('${await GmHub.base()}/vod/profiles'))
          .timeout(const Duration(seconds: 10));
      _setProfiles(res, (await SharedPreferences.getInstance()).getInt(_keyProfile));
      return true;
    } catch (e) {
      debugPrint('GM: profilerna gick inte att hämta (${e.runtimeType})');
      return false;
    }
  }

  /// Nästa profil på den här enheten.
  static Future<void> nextProfile() async {
    if (profiles.length < 2) return;
    final i = profiles.indexWhere((p) => p.id == profile?.id);
    final next = profiles[(i + 1) % profiles.length];
    await (await SharedPreferences.getInstance()).setInt(_keyProfile, next.id);
    await loadProfiles();
  }

  /// Regionen som [nextRegion] byter till, null när profilen inte kan byta.
  static String? get upcoming => profile == null || profile!.kids || choices.length < 2
      ? null
      : choices[(choices.indexOf(choice) + 1) % choices.length];

  /// Nästa region, sparas i hubben på profilen. false = det gick inte.
  static Future<bool> nextRegion() async {
    final p = profile;
    final next = upcoming;
    if (p == null || next == null) return false;
    try {
      final res = await gmHttp
          .put(Uri.parse('${await GmHub.base()}/vod/profiles/${p.id}'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode({'region': next}))
          .timeout(const Duration(seconds: 10));
      _setProfiles(res, p.id);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------- Kanaler som bara finns i hubben ----------
  static final _channels = <String, (DateTime, List<GmHubChannel>)>{};
  static final _prefix = RegExp(r'^[A-Z]{2} · ');

  // Sveriges programbilder: kanalnamn (norm) -> tablån sex timmar framåt. Polyfin ger bara sin
  // egen kopia av guidens bild, och ur den går det inte att hitta bilden utan text.
  static var _svTabla = const <String, List<GmHubProgram>>{};
  static DateTime? _svNext;

  /// Hubben har svarat (eller misslyckats) minst en gång: först då får Polyfins bild visas.
  static bool get imagesReady => !GmHub.enabled || _svNext != null && !_svLoading;
  static bool _svLoading = false;

  /// Hämtar Sveriges programbilder en gång i timmen, efter ett fel igen efter fem minuter.
  /// True när något nytt har kommit.
  static Future<bool> loadImages() async {
    final now = DateTime.now();
    if (!GmHub.enabled || _svLoading || (_svNext?.isAfter(now) ?? false)) return false;
    _svLoading = _svNext == null;
    _svNext = now.add(const Duration(minutes: 5));
    try {
      List<GmHubChannel> all;
      try {
        all = await _fetch('SE', 6);
      } catch (_) {
        // Hubben kan svara fel när två anrop kommer i samma ögonblick: ett försök till.
        await Future<void>.delayed(const Duration(seconds: 2));
        all = await _fetch('SE', 6);
      }
      final map = <String, List<GmHubProgram>>{};
      for (final c in all) {
        map.putIfAbsent(GmHub.norm(c.name), () => c.programs);
      }
      _svTabla = map;
      _svNext = now.add(const Duration(hours: 1));
    } catch (_) {
      // Polyfins bild visas så länge.
    } finally {
      _svLoading = false;
    }
    return true;
  }

  /// Guidens egen bildadress för ett program på en svensk kanal, eller null.
  static String? imageOf(String channel, String title, DateTime start) =>
      findImage(_svTabla[GmHub.norm(channel)] ?? const [], title, start);

  static String? findImage(List<GmHubProgram> programs, String title, DateTime start) {
    Duration off(GmHubProgram p) => p.start.difference(start).abs();
    final hit = programs.where((p) => off(p) < const Duration(minutes: 2)).firstOrNull ??
        programs.where((p) => p.title == title && off(p) < const Duration(minutes: 30)).firstOrNull;
    return hit == null || hit.image.isEmpty ? null : hit.image;
  }

  static Future<List<GmHubChannel>> channels(String region) async {
    final had = _channels[region];
    if (had != null && DateTime.now().difference(had.$1) < const Duration(minutes: 10)) return had.$2;
    final out = await _fetch(region, 72);
    _channels[region] = (DateTime.now(), out);
    return out;
  }

  static Future<List<GmHubChannel>> _fetch(String region, int hours) async {
    final res = await gmHttp
        .get(Uri.parse('${await GmHub.base()}/enhet/kanaler?region=$region&hours=$hours'))
        .timeout(const Duration(seconds: 20));
    if (!GmAuth.check(res) || res.statusCode != 200) {
      throw GmHubException('Hubben svarade ${res.statusCode}.');
    }
    return parseChannels(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
  }

  static List<GmHubChannel> parseChannels(Map<String, dynamic> j) {
    DateTime at(Object? s) => DateTime.fromMillisecondsSinceEpoch((s as num).toInt() * 1000);
    return [
      for (final raw in (j['channels'] as List? ?? const []))
        if (raw case final Map<String, dynamic> c)
          GmHubChannel(
            (c['number'] as num?)?.toInt() ?? 0,
            c['token'] as String? ?? '',
            c['name'] as String? ?? '',
            c['logo'] as String? ?? '',
            (c['group'] as String? ?? '').replaceFirst(_prefix, ''),
            [
              for (final p in (c['programs'] as List? ?? const []))
                GmHubProgram(at((p as Map)['start']), at(p['stop']), p['title'] as String? ?? '',
                    p['desc'] as String? ?? '', p['image'] as String? ?? ''),
            ]..sort((a, b) => a.start.compareTo(b.start)),
            GmHub.parseOffAir(c['off_air']),
          ),
    ];
  }

  // ---------- Sport ----------
  /// Spanska ligor i sportmenyn när Spanien är valt.
  static List<GmLeague> get leagues => choice == 'ES' || (mixed && account.contains('ES'))
      ? const [
          GmLeague('LaLiga', 'Fotboll', r'\bla ?liga\b'),
          GmLeague('Liga de Campeones', 'Fotboll', r'liga de campeones|champions league'),
          GmLeague('Copa del Rey', 'Fotboll', r'copa del rey'),
          GmLeague('ACB', 'Basket', r'\bacb\b|endesa'),
        ]
      : const [];

  /// Märket på ett sportkort när länderna blandas: "ES" eller "SE · ES".
  static String? badge(GmSportEvent e) {
    if (!mixed) return null;
    final lands = {for (final c in e.channels) c.country}.toList()
      ..sort((a, b) => account.indexOf(a).compareTo(account.indexOf(b)));
    return lands.any((l) => l != account.first) ? lands.join(' · ') : null;
  }
}

/// Väntar på hubbens besked om ändrade listor och profiler medan någon GM-sida finns kvar
/// och appen visas.
class GmListSignal {
  GmListSignal._();
  static int _users = 0;
  static bool _running = false;
  static String _rev = '';
  static String _profileRev = '';
  static Completer<void> _woken = Completer<void>();

  static void start() {
    _users++;
    _wake();
    if (!_running) unawaited(_run());
  }

  static void _wake() {
    if (!_woken.isCompleted) _woken.complete();
  }

  /// Appen är tillbaka i förgrunden.
  static void resumed() {
    unawaited(GmRegion.loadProfiles());
    _wake();
  }

  static void stop() => _users--;

  static Future<void> _run() async {
    _running = true;
    while (_users > 0) {
      if (_woken.isCompleted) _woken = Completer<void>();
      final woken = _woken.future;
      var wait = const Duration(seconds: 20);
      final life = WidgetsBinding.instance.lifecycleState;
      if (GmHub.enabled && GmAuth.signedIn && (life == null || life == AppLifecycleState.resumed)) {
        try {
          // En väntan som legat i bakgrunden kan vara död: _wake() överger den.
          final res = await Future.any<http.Response?>([
            gmHttp
                .get(Uri.parse('${await GmHub.base()}/enhet/signal?rev=$_rev&profil=$_profileRev'))
                .timeout(const Duration(seconds: 70)),
            woken.then((_) => null),
          ]);
          if (res == null) continue;
          if (GmAuth.check(res) && res.statusCode == 200) {
            wait = const Duration(seconds: 1);
            final j = jsonDecode(res.body) as Map;
            final profile = j['profile_rev'] as String? ?? '';
            if (profile != _profileRev) {
              if (await GmRegion.loadProfiles()) {
                _profileRev = profile;
                debugPrint('GM: profilerna lästa, region ${GmRegion.choice}');
              } else {
                wait = const Duration(seconds: 5);
              }
            }
            final rev = j['list_rev'] as String? ?? '';
            if (rev.isNotEmpty && rev != _rev) {
              final before = _rev;
              _rev = rev;
              if (before.isNotEmpty) {
                if (before.split('-').first != rev.split('-').first) {
                  await GmAuth.refresh();
                  await GmRegion.loadProfiles();
                  GmRegion.reload();
                } else {
                  GmRegion.listChanged();
                }
                debugPrint('GM: kanallistan är version $rev, kanalerna läses om');
              }
            }
          }
        } catch (_) {
          // Hubben svarar inte: försök igen om en stund.
        }
      }
      if (_users <= 0) break;
      await woken.timeout(wait, onTimeout: () {});
    }
    _running = false;
  }
}
