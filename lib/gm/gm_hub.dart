// Goldenmonkey: klient mot EPG-hubben (sports.json och lineup.json).
//
// Hubben bygger färdiga listor åt appen: sportsändningar med gren, liga, live
// och alla kanaler som visar samma match (PPV inräknat). Appen spelar sedan upp
// via Jellyfin/Polyfin-kanalen, så fördelaren och omkodningen fungerar som vanligt.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:server_core/server_core.dart';

import 'gm_auth.dart';
import 'gm_region.dart';

/// Hubbens adress. Sätts vid bygget med --dart-define=GM_HUB_URL=...
const String kGmHubUrl = String.fromEnvironment(
  'GM_HUB_URL',
  defaultValue: 'http://192.168.1.194:8091',
);

/// Hubbens publika adress utanför hemnätet (via Caddy). Ingen hemlighet: varje
/// anrop kräver enhetens token (gm_auth.dart). Tom = bara hemnätet.
const String kGmHubPublic = String.fromEnvironment(
  'GM_HUB_PUBLIC',
  defaultValue: 'https://epg.goldenmonkey.tv',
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

  /// Hubbens kanal-token (samma som i /play/<token>.ts), för kanaltester.
  final String token;

  /// Kanalens region (SE, ES). Bara Sveriges kanaler finns i Polyfin.
  final String country;

  const GmChannelRef({
    required this.number,
    required this.id,
    required this.name,
    required this.tune,
    required this.logo,
    required this.start,
    required this.ppv,
    this.token = '',
    this.country = 'SE',
  });

  factory GmChannelRef.fromJson(Map<String, dynamic> j) => GmChannelRef(
    number: (j['number'] as num?)?.toInt() ?? 0,
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    tune: j['tune'] as String? ?? j['name'] as String? ?? '',
    logo: j['logo'] as String? ?? '',
    start: DateTime.tryParse(j['start'] as String? ?? '')?.toLocal(),
    ppv: j['ppv'] == true,
    country: j['country'] as String? ?? 'SE',
    token: j['token'] as String? ?? '',
  );

  /// true = fungerar, false = fungerar inte, null = inte testad (eller bara
  /// testad innan sändningen började, då PPV ofta visar en platshållare).
  bool? get healthy {
    final h = GmHub.instance.health[token];
    if (h == null) return null;
    final s = start;
    if (!h.ok && s != null && h.checked.isBefore(s.add(const Duration(minutes: 2)))) return null;
    return h.ok;
  }
}

class GmHealth {
  final bool ok;
  final String why;
  final DateTime checked;
  const GmHealth(this.ok, this.why, this.checked);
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

  /// Kanalens dygnsprogram (t.ex. Rally-TV 17–05), inget riktigt event.
  final bool filler;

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
    this.filler = false,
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
      filler: j['filler'] == true,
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

/// Ett fel med en text som kan visas. Innehåller aldrig adress eller biljett.
class GmHubException implements Exception {
  final String message;
  const GmHubException(this.message);
  @override
  String toString() => message;
}

class GmHub {
  GmHub._();
  static final GmHub instance = GmHub._();

  static String _strip(String u) => u.replaceAll(RegExp(r'/+$'), '');
  static final String _local = _strip(kGmHubUrl);
  static final String _remote = _strip(kGmHubPublic);
  static String _origin = _local.isNotEmpty ? _local : _remote;
  static DateTime? _checked;

  static bool get enabled => _local.isNotEmpty || _remote.isNotEmpty;

  /// Hubben i hemnätet om den svarar snabbt, annars den publika adressen, utan
  /// sökväg (inloggningen använder /device/... direkt). Kontrolleras högst varannan minut.
  static Future<String> origin() async {
    if (_remote.isEmpty || _local.isEmpty) return _origin;
    final at = _checked;
    if (at != null && DateTime.now().difference(at) < const Duration(minutes: 2)) return _origin;
    _checked = DateTime.now();
    try {
      final res = await http
          .get(Uri.parse('$_local/out/health.json'))
          .timeout(const Duration(milliseconds: 1500));
      _origin = res.statusCode == 200 ? _local : _remote;
    } catch (_) {
      _origin = _remote;
    }
    return _origin;
  }

  /// Adressen för appens anrop: <hubb>/app. Token går som Authorization (gmHttp).
  static Future<String> base() async {
    await GmAuth.init();
    return '${await origin()}/app';
  }

  /// Spelbar adress för en ström i hubben ([path] från [catchupUrl] eller
  /// [startOverUrl]). Spelaren kan inte skicka Authorization: hubben ger en
  /// biljett som gäller bara den här strömmen och den här enheten.
  static Future<String> playUrl(String path) async {
    final uri = Uri.parse(path);
    final res = await gmHttp
        .post(
          Uri.parse('${await base()}/enhet/biljett'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'path': uri.path}),
        )
        .timeout(const Duration(seconds: 10));
    if (!GmAuth.check(res)) {
      throw GmHubException(res.statusCode == 403 ? 'Kontot har gått ut eller är spärrat.' : 'Logga in igen under Live TV.');
    }
    if (res.statusCode != 200) throw GmHubException('Hubben svarade ${res.statusCode}.');
    final url = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['url'] as String;
    return '$_origin$url${uri.hasQuery ? '?${uri.query}' : ''}';
  }

  /// Kanallistan har ändrats: hämta om vid nästa fråga, men behåll det gamla så länge.
  void markStale() {
    if (_lineupAt != null) _lineupAt = DateTime(2000);
    if (_sportsAt != null) _sportsAt = DateTime(2000);
  }

  /// Glömmer allt som hämtats, när enheten loggas ut.
  void reset() {
    _sports = null;
    _sportsAt = null;
    health = const {};
    _groupByName = null;
    _catchupByName = const {};
    _tokenByName = const {};
    _logoByName = const {};
    _offAirByName = const {};
    _archive = null;
    _groupOrder = const [];
    _lineupAt = null;
  }

  GmSports? _sports;
  DateTime? _sportsAt;
  String? _sportsFor;

  /// Senaste kanaltester från hubben (token -> status).
  Map<String, GmHealth> health = const {};

  Future<void> loadHealth() async {
    try {
      final res = await gmHttp
          .get(Uri.parse('${await base()}/out/health.json'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      health = {
        for (final e in ((data['channels'] as Map?) ?? const {}).entries)
          e.key.toString(): GmHealth(
            (e.value as Map)['ok'] == true,
            (e.value as Map)['why']?.toString() ?? '',
            DateTime.fromMillisecondsSinceEpoch((((e.value as Map)['checked'] as num?) ?? 0).toInt() * 1000),
          ),
      };
    } catch (_) {}
  }

  /// Rapportera en kanal som trasig (gäller tills hubbens nästa lyckade test).
  Future<bool> reportBroken(String token) async {
    if (token.isEmpty) return false;
    try {
      final res = await gmHttp
          .post(Uri.parse('${await base()}/health/report/$token'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        health = {...health, token: GmHealth(false, 'rapporterad från appen', DateTime.now())};
        return true;
      }
    } catch (_) {}
    return false;
  }
  Map<String, String>? _channelIds;

  Future<GmSports> sports({bool force = false}) async {
    await GmRegion.ready();
    final cached = _sports;
    final region = GmRegion.choice;
    if (!force &&
        cached != null &&
        _sportsFor == region &&
        DateTime.now().difference(_sportsAt!) < const Duration(minutes: 2)) {
      return cached;
    }
    final res = await gmHttp
        .get(Uri.parse('${await base()}/out/sports.json?region=$region'))
        .timeout(const Duration(seconds: 15));
    if (!GmAuth.check(res) || res.statusCode != 200) {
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
    await loadHealth();
    _sports = GmSports(sports, events);
    _sportsAt = DateTime.now();
    _sportsFor = region;
    return _sports!;
  }

  /// Jämförbart kanalnamn: "SE: TV4 Hockey ᴴᴰ ◉" och "TV4 Hockey" blir båda "tv4hockey".
  static String norm(String s) {
    var t = s.toLowerCase();
    // Upphöjda/små bokstäver (ᴴᴰ, ⁵⁰ᶠᵖˢ) och symboler bort
    t = t.replaceAll(RegExp(r'[ʰ-˿ᴀ-ᶿ⁰-₟■-◿☀-➿]'), ' ');
    t = t.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
    // Landsprefix: "SE:", "SE |", "SWE -"
    t = t.replaceFirst(RegExp(r'^\s*(se|swe|sv|sverige|nordic)\s*[:|\-–]\s*'), '');
    t = t.replaceAll(RegExp(r'\b(hd|fhd|uhd|sd|4k|hevc|h265|raw|50fps|fps|backup|se|swe)\b'), ' ');
    return t.replaceAll(RegExp(r'[^a-z0-9åäöæøéü]+'), '');
  }

  int? lastChannelCount;

  /// Hubbens kanal -> Jellyfin/Polyfin-kanalens id, via kanalnamnet.
  /// Först exakt (efter [norm]), sedan det närmaste namnet som börjar likadant.
  Future<String?> jellyfinChannelId(GmChannelRef ref) async {
    if (ref.country != 'SE') return null;
    var map = _channelIds;
    if (map == null || map.isEmpty) {
      final client = GetIt.instance<MediaServerClient>();
      final response = await client.liveTvApi.getChannels(
        enableTotalRecordCount: false,
        userId: client.userId,
      );
      map = <String, String>{};
      for (final raw in (response['Items'] as List? ?? const [])) {
        final item = raw as Map;
        final id = item['Id']?.toString();
        final name = item['Name']?.toString();
        if (id == null || name == null) continue;
        map.putIfAbsent(norm(name), () => id);
      }
      lastChannelCount = map.length;
      _channelIds = map;
    }
    for (final n in {norm(ref.tune), norm(ref.name)}) {
      if (n.isEmpty) continue;
      final exact = map[n];
      if (exact != null) return exact;
    }
    // Närmaste: kortaste namn som innehåller vårt (eller tvärtom), minst 4 tecken
    final want = norm(ref.tune).isNotEmpty ? norm(ref.tune) : norm(ref.name);
    if (want.length < 4) return null;
    String? best;
    var bestLen = 1 << 30;
    map.forEach((k, id) {
      if ((k.contains(want) || want.contains(k)) && k.length >= 4 && k.length < bestLen) {
        best = id;
        bestLen = k.length;
      }
    });
    return best;
  }

  /// För felsökning: några namn från Polyfin som liknar det vi letar efter.
  List<String> similarNames(GmChannelRef ref) {
    final map = _channelIds ?? const <String, String>{};
    final want = norm(ref.tune);
    final head = want.length >= 3 ? want.substring(0, 3) : want;
    return map.keys.where((k) => k.startsWith(head)).take(4).toList();
  }

  void clearChannelCache() => _channelIds = null;

  Map<String, String>? _groupByName;
  Map<String, int> _catchupByName = const {};
  Map<String, String> _tokenByName = const {};
  Map<String, String> _logoByName = const {};
  Map<String, List<(DateTime, DateTime)>> _offAirByName = const {};
  Set<String> _ppvNames = const {};

  /// Hubbens logga för en Polyfin-kanal, samma som i Vesper GM. Null om hubben saknar kanalen.
  /// Hubben ger kontot publika adresser (`/live/logo/<nyckel>/<fil>`), så de gäller också utanför
  /// hemnätet. En äldre hubb nämner hemnätets adress: den går bara att hämta hemma, och utanför
  /// gäller då Polyfins logga.
  String? logoOf(String channelName) {
    final logo = _logoByName[norm(channelName)];
    return logo != null && logoReachable(logo, home: _origin == _local, local: _local) ? logo : null;
  }

  /// Går [logo] att hämta härifrån? Allt utom hemnätets adress ([local]) när appen är ute.
  @visibleForTesting
  static bool logoReachable(String logo, {required bool home, required String local}) =>
      home || local.isEmpty || !logo.startsWith(local);

  /// Kanalen visar bara en platshållare ("Sändningsuppehåll") vid [t]. Hubben avgör vad som är en platshållare.
  bool isOffAir(String channelName, DateTime t) => offAirAt(_offAirByName[norm(channelName)], t);

  static bool offAirAt(List<(DateTime, DateTime)>? times, DateTime t) =>
      times != null && times.any((w) => !t.isBefore(w.$1) && t.isBefore(w.$2));

  /// Programmet är en platshållare enligt hubben. Ett pågående uppehåll kan ha börjat före hubbens tid,
  /// så det prövas mot klockan nu, övriga mot programmets mitt.
  static bool isPlaceholder(List<(DateTime, DateTime)>? times, DateTime start, DateTime end, DateTime now) =>
      offAirAt(times, !now.isBefore(start) && now.isBefore(end) ? now : start.add(end.difference(start) ~/ 2));

  List<(DateTime, DateTime)>? offAirOf(String channelName) => _offAirByName[norm(channelName)];

  /// Kanalnamn (norm) -> hubbens uppehåll. Också namnen som PPV-kanalerna har haft ("former"): efter matchen
  /// tar hubben bort kanalen eller ger den nästa matchs namn, men Jellyfin har kvar det gamla.
  static Map<String, List<(DateTime, DateTime)>> offAirByName(Map<String, dynamic> lineup) {
    final map = <String, List<(DateTime, DateTime)>>{};
    for (final key in const ['channels', 'former']) {
      for (final c in (lineup[key] as List? ?? const [])) {
        final name = norm((c as Map)['name']?.toString() ?? '');
        if (name.isNotEmpty) map.putIfAbsent(name, () => parseOffAir(c['off_air']));
      }
    }
    return map;
  }

  /// PPV-kanalernas namn (norm), också de tidigare.
  static Set<String> ppvNames(Map<String, dynamic> lineup) => {
    for (final key in const ['channels', 'former'])
      for (final c in (lineup[key] as List? ?? const []))
        if ((c as Map)['group'] == 'PPV') norm(c['name']?.toString() ?? ''),
  };

  /// Texten när kanalen inte har något program.
  static String emptyText({required bool ppv}) => ppv ? 'Ingen sändning' : 'Ingen tablå';

  bool isPpv(String channelName) => _ppvNames.contains(norm(channelName));

  /// off_air i hubbens kanallistor: [[start, stopp], ...] i unixtid. Saknas i en äldre hubb.
  static List<(DateTime, DateTime)> parseOffAir(Object? raw) => [
    for (final w in (raw as List? ?? const []))
      if (w case [final num a, final num b])
        (
          DateTime.fromMillisecondsSinceEpoch(a.toInt() * 1000),
          DateTime.fromMillisecondsSinceEpoch(b.toInt() * 1000),
        ),
  ];

  // token -> (från, till) för program som faktiskt finns i leverantörens arkiv
  Map<String, (DateTime, DateTime)>? _archive;
  List<String> _groupOrder = const [];

  /// Kanalnamn (norm) -> antal dagar catch-up enligt hubben. Fylls av groupsByName().
  Map<String, int> get catchupDays => _catchupByName;

  /// Catch-up-väg i hubben (spelas via [playUrl]) för ett sänt program, eller null om kanalen
  /// saknar catch-up / inte finns i lineup.json. Hämtar en minut före start och
  /// några minuter efter slut, eftersom tablå och sändning sällan stämmer exakt.
  String? catchupUrl(String channelName, DateTime start, DateTime end) {
    final key = norm(channelName);
    final token = _tokenByName[key];
    final days = _catchupByName[key] ?? 0;
    if (token == null || days <= 0) return null;
    final now = DateTime.now();
    if (now.difference(start).inDays >= days || !end.isBefore(now.add(const Duration(minutes: 1)))) {
      return null;
    }
    // Hubben kontrollerar vad som verkligen finns i arkivet (catchup.json)
    final archive = _archive;
    if (archive != null) {
      final w = archive[token];
      if (w == null) return null;
      // Arkivet växer hela tiden framåt; kontrollen körs var tredje timme, så
      // bara början av fönstret begränsar. Det som sänts sedan dess finns också.
      if (start.isBefore(w.$1.subtract(const Duration(minutes: 5)))) return null;
    }
    final from = start.subtract(const Duration(minutes: 1));
    final minutes = end.difference(from).inMinutes + 4;
    return '/catchup/$token.ts?start=${from.millisecondsSinceEpoch ~/ 1000}&dur=$minutes';
  }
  DateTime? _lineupAt;

  /// Gruppen för en kanal (efter namn), om lineup.json är inläst.
  String? groupOf(String channelName) => _groupByName?[norm(channelName)];

  /// Grupperna från hubbens lineup.json (Sverige, Sport, PPV ...), i hubbens ordning.
  List<String> get groupOrder => _groupOrder;

  /// Kanalnamn (som Polyfin visar det) -> grupp. Tom karta om hubben inte svarar.
  Future<Map<String, String>> groupsByName({bool force = false}) async {
    final cached = _groupByName;
    if (!force && cached != null &&
        DateTime.now().difference(_lineupAt!) < const Duration(minutes: 10)) {
      return cached;
    }
    try {
      final res = await gmHttp
          .get(Uri.parse('${await base()}/out/lineup.json?region=SE'))
          .timeout(const Duration(seconds: 15));
      if (!GmAuth.check(res) || res.statusCode != 200) return cached ?? const {};
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final map = <String, String>{};
      final catchup = <String, int>{};
      final tokens = <String, String>{};
      final logos = <String, String>{};
      for (final c in (data['channels'] as List? ?? const [])) {
        final m = c as Map;
        final name = m['name']?.toString() ?? '';
        final group = m['group']?.toString() ?? '';
        if (name.isNotEmpty && group.isNotEmpty) map.putIfAbsent(norm(name), () => group);
        final logo = m['logo']?.toString() ?? '';
        if (name.isNotEmpty && logo.isNotEmpty) logos.putIfAbsent(norm(name), () => logo);
        final days = (m['catchup_days'] as num?)?.toInt() ?? 0;
        if (name.isNotEmpty && days > 0) catchup.putIfAbsent(norm(name), () => days);
        final play = m['play']?.toString() ?? '';
        final tok = RegExp(r'/play/([^/?#]+?)(?:\.\w+)?$').firstMatch(play)?.group(1);
        if (name.isNotEmpty && tok != null) tokens.putIfAbsent(norm(name), () => tok);
      }
      _tokenByName = tokens;
      _logoByName = logos;
      _offAirByName = offAirByName(data);
      _ppvNames = ppvNames(data);
      _archive = await _loadArchive();
      final archive = _archive;
      _catchupByName = archive == null
          ? catchup
          : {
              for (final e in catchup.entries)
                if (archive.containsKey(tokens[e.key])) e.key: e.value,
            };
      _groupOrder = [
        for (final g in (data['groups'] as List? ?? const []))
          (g as Map)['name']?.toString() ?? '',
      ].where((g) => g.isNotEmpty).toList();
      _groupByName = map;
      _lineupAt = DateTime.now();
      return map;
    } catch (_) {
      return cached ?? const {};
    }
  }

  /// "Börja om": catch-up-väg (spelas via [playUrl]) för ett program som pågår just nu, från dess
  /// början. Null om kanalen inte har verifierat arkiv.
  String? startOverUrl(String channelName, DateTime start, DateTime end) {
    final key = norm(channelName);
    final token = _tokenByName[key];
    if (token == null || (_catchupByName[key] ?? 0) <= 0) return null;
    final now = DateTime.now();
    if (!start.isBefore(now.subtract(const Duration(minutes: 1))) || !end.isAfter(now)) return null;
    final archive = _archive;
    if (archive != null) {
      final w = archive[token];
      if (w == null || start.isBefore(w.$1.subtract(const Duration(minutes: 5)))) return null;
    }
    final from = start.subtract(const Duration(minutes: 1));
    final minutes = end.difference(from).inMinutes + 4;
    return '/catchup/$token.ts?start=${from.millisecondsSinceEpoch ~/ 1000}&dur=$minutes';
  }

  /// /out/catchup.json: null om hubben inte har en (äldre hubb) eller inte svarar.
  Future<Map<String, (DateTime, DateTime)>?> _loadArchive() async {
    try {
      final res = await gmHttp
          .get(Uri.parse('${await base()}/out/catchup.json'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final out = <String, (DateTime, DateTime)>{};
      for (final e in ((data['channels'] as Map?) ?? const {}).entries) {
        final m = e.value as Map;
        final from = (m['from'] as num?)?.toInt();
        final to = (m['to'] as num?)?.toInt();
        if (from == null || to == null) continue;
        out[e.key.toString()] = (
          DateTime.fromMillisecondsSinceEpoch(from * 1000),
          DateTime.fromMillisecondsSinceEpoch(to * 1000),
        );
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}
