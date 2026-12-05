// Goldenmonkey: klient mot EPG-hubben (sports.json och lineup.json).
//
// Hubben bygger färdiga listor åt appen: sportsändningar med gren, liga, live
// och alla kanaler som visar samma match (PPV inräknat). Appen spelar sedan upp
// via Jellyfin/Polyfin-kanalen, så fördelaren och omkodningen fungerar som vanligt.
import 'dart:convert';

import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:server_core/server_core.dart';

/// Hubbens adress. Sätts vid bygget med --dart-define=GM_HUB_URL=...
const String kGmHubUrl = String.fromEnvironment(
  'GM_HUB_URL',
  defaultValue: 'http://192.168.1.194:8091',
);

class GmChannelRef {
  final int number;
  final String id;
  final String name;

  /// Kanalnamnet i m3u-listan (det Polyfin visar). För PPV är [name] etiketten
  /// ("VIAPLAY PPV 3") medan detta är "21:00 Djurgården – AIK".
  final String tune;
  final String logo;
  final DateTime? start;
  final bool ppv;

  const GmChannelRef({
    required this.number,
    required this.id,
    required this.name,
    required this.tune,
    required this.logo,
    required this.start,
    required this.ppv,
  });

  factory GmChannelRef.fromJson(Map<String, dynamic> j) => GmChannelRef(
    number: (j['number'] as num?)?.toInt() ?? 0,
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    tune: j['tune'] as String? ?? j['name'] as String? ?? '',
    logo: j['logo'] as String? ?? '',
    start: DateTime.tryParse(j['start'] as String? ?? '')?.toLocal(),
    ppv: j['ppv'] == true,
  );
}

enum GmEventState { live, upcoming, past }

class GmSportEvent {
  final String title;
  final String league;
  final String sport;
  final GmEventState state;
  final DateTime start;
  final DateTime stop;
  final String image;
  final String desc;
  final bool ppv;
  final List<GmChannelRef> channels;

  const GmSportEvent({
    required this.title,
    required this.league,
    required this.sport,
    required this.state,
    required this.start,
    required this.stop,
    required this.image,
    required this.desc,
    required this.ppv,
    required this.channels,
  });

  factory GmSportEvent.fromJson(Map<String, dynamic> j) {
    final state = switch (j['state']) {
      'live' => GmEventState.live,
      'past' => GmEventState.past,
      _ => GmEventState.upcoming,
    };
    return GmSportEvent(
      title: j['title'] as String? ?? '',
      league: j['league'] as String? ?? '',
      sport: j['sport'] as String? ?? 'Övrigt',
      state: state,
      start: DateTime.parse(j['start'] as String).toLocal(),
      stop: DateTime.parse(j['stop'] as String).toLocal(),
      image: j['image'] as String? ?? '',
      desc: j['desc'] as String? ?? '',
      ppv: j['ppv'] == true,
      channels: [
        for (final c in (j['channels'] as List? ?? const []))
          GmChannelRef.fromJson(Map<String, dynamic>.from(c as Map)),
      ],
    );
  }

  /// Live räknat från klockan nu, inte från när hubben skrev filen.
  GmEventState get stateNow {
    final now = DateTime.now();
    if (now.isBefore(start)) return GmEventState.upcoming;
    if (now.isBefore(stop)) return GmEventState.live;
    return GmEventState.past;
  }

  double get progress {
    final total = stop.difference(start).inSeconds;
    if (total <= 0) return 0;
    final done = DateTime.now().difference(start).inSeconds;
    return (done / total).clamp(0.0, 1.0);
  }
}

class GmSports {
  final List<String> sports;
  final List<GmSportEvent> events;
  const GmSports(this.sports, this.events);
}

class GmHub {
  GmHub._();
  static final GmHub instance = GmHub._();

  static String get baseUrl => kGmHubUrl.replaceAll(RegExp(r'/+$'), '');
  static bool get enabled => baseUrl.isNotEmpty;

  GmSports? _sports;
  DateTime? _sportsAt;
  Map<String, String>? _channelIds;

  Future<GmSports> sports({bool force = false}) async {
    final cached = _sports;
    if (!force &&
        cached != null &&
        DateTime.now().difference(_sportsAt!) < const Duration(minutes: 2)) {
      return cached;
    }
    final res = await http
        .get(Uri.parse('$baseUrl/out/sports.json'))
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Hubben svarade ${res.statusCode}');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final sports = [
      for (final s in (data['sports'] as List? ?? const []))
        (s as Map)['name'] as String,
    ];
    final events = [
      for (final e in (data['events'] as List? ?? const []))
        GmSportEvent.fromJson(Map<String, dynamic>.from(e as Map)),
    ];
    _sports = GmSports(sports, events);
    _sportsAt = DateTime.now();
    return _sports!;
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9åäöæøéü]+'), '');

  /// Hubbens kanal -> Jellyfin/Polyfin-kanalens id, via kanalnamnet
  /// (hubben skriver samma namn i m3u-listan som Polyfin läser).
  Future<String?> jellyfinChannelId(GmChannelRef ref) async {
    var map = _channelIds;
    if (map == null) {
      final client = GetIt.instance<MediaServerClient>();
      final response = await client.liveTvApi.getChannels(
        enableTotalRecordCount: false,
        userId: client.userId,
      );
      map = <String, String>{};
      for (final raw in (response['Items'] as List? ?? const [])) {
        final item = raw as Map;
        final id = item['Id'] as String?;
        final name = item['Name'] as String?;
        if (id == null || name == null) continue;
        map.putIfAbsent(_norm(name), () => id);
      }
      _channelIds = map;
    }
    return map[_norm(ref.tune)] ?? map[_norm(ref.name)];
  }

  void clearChannelCache() => _channelIds = null;
}
