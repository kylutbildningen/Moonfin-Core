// Goldenmonkey: Tablå i Sappa-stil.
//
// Rader = kanaler, block = program på en tidslinje. Färger:
//   gul      = programmet du står på
//   turkos   = redan sänt (↻ om kanalen har catch-up i hubben)
//   blå      = pågår eller kommer
// En vertikal linje visar klockan nu. Pågående program har en förloppsstapel.
// Kategori-knapparna tonar ner program som inte matchar.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../ui/navigation/destinations.dart';
import '../ui/widgets/bounded_network_image.dart';
import 'gm_catchup_screen.dart';
import 'gm_hub.dart';
import 'gm_region.dart';
import 'gm_region_player.dart';
import 'gm_stable_list.dart';
import 'gm_stock.dart';
import 'gm_ui.dart' show GmTextLogo;

const _bg = Color(0xFF06101A);
const _muted = Color(0xFFB9C9D6);
const _accent = Color(0xFF4FD1C5);
const _live = Color(0xFFD93A4A);
const _chip = Color(0xD9285A7D);
const _past = Color(0xFF39C6C0);
const _future = Color(0xFF1C5C9A);
const _focus = Color(0xFFE8E15A);
const _rowBg = Color(0xFF0E1C2B);

const _rowH = 54.0;
const _chanW = 170.0;
const _windowMin = 150; // så många minuter syns i bredd

class _Channel {
  final String id;
  final String name;
  final String number;
  final String? logoTag;
  final String group;
  final int catchupDays;

  /// Kanal som spelas direkt från hubben (Spanien), med egen logga och tablå.
  final GmHubChannel? hub;
  _Channel(this.id, this.name, this.number, this.logoTag, this.group, this.catchupDays, {this.hub});

  int get sortNumber => int.tryParse(number.split('.').first) ?? 1 << 30;
}

class _Program {
  final String id;
  final String channelId;
  final String name;
  final String? episodeTitle;
  final DateTime start;
  final DateTime end;
  final String? overview;
  final List<String> genres;
  final String? imageTag;
  final int? season;
  final int? episode;
  final Set<String> cats;

  /// Bildens adress för program som kommer från hubben.
  final String image;

  _Program._(this.id, this.channelId, this.name, this.episodeTitle, this.start, this.end,
      this.overview, this.genres, this.imageTag, this.season, this.episode, this.cats, {this.image = ''});

  factory _Program.hub(String channelId, GmHubProgram p) => _Program._(
      '$channelId ${p.start.millisecondsSinceEpoch}', channelId, p.title, null, p.start, p.end,
      p.desc.isEmpty ? null : p.desc, const [], null, null, null, _categories(const {}, const [], p.title),
      image: p.image);

  factory _Program.fromJson(Map<String, dynamic> j) {
    final genres = [for (final g in (j['Genres'] as List? ?? const [])) g.toString()];
    final name = j['Name'] as String? ?? '';
    return _Program._(
      j['Id']?.toString() ?? '',
      j['ChannelId']?.toString() ?? '',
      name,
      j['EpisodeTitle'] as String?,
      DateTime.parse(j['StartDate'] as String).toLocal(),
      DateTime.parse(j['EndDate'] as String).toLocal(),
      j['Overview'] as String?,
      genres,
      (j['ImageTags'] as Map?)?['Primary'] as String?,
      (j['ParentIndexNumber'] as num?)?.toInt(),
      (j['IndexNumber'] as num?)?.toInt(),
      _categories(j, genres, name),
    );
  }

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);
  bool isPastAt(DateTime t) => !end.isAfter(t);

  double progressAt(DateTime t) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }
}

const _categoryNames = ['Alla', 'Sport', 'Nyheter', 'Film', 'Serier', 'Barn', 'Dokumentär'];

Set<String> _categories(Map<String, dynamic> j, List<String> genres, String name) {
  final g = genres.map((e) => e.toLowerCase()).toList();
  bool any(List<String> keys) => g.any((x) => keys.any(x.contains));
  final n = name.toLowerCase();
  return {
    if (j['IsSports'] == true ||
        any(['sport', 'soccer', 'football', 'hockey', 'equestrian', 'tennis', 'golf', 'handball']) ||
        n.startsWith('live:') && (n.contains('fotboll') || n.contains('hockey') || n.contains('shl')))
      'Sport',
    if (j['IsNews'] == true ||
        any(['news', 'nyhet']) ||
        RegExp(r'\b(rapport|aktuellt|nyheter|nyhetsmorgon|tv4nyheterna|kulturnyheterna)\b').hasMatch(n))
      'Nyheter',
    if (j['IsMovie'] == true || any(['movie', 'film'])) 'Film',
    if (j['IsSeries'] == true || any(['series', 'serie', 'drama', 'comedy', 'reality'])) 'Serier',
    if (j['IsKids'] == true || any(['kids', 'children', 'barn', 'animation'])) 'Barn',
    if (any(['documentary', 'dokument', 'nature', 'history'])) 'Dokumentär',
  };
}

const _genreSv = {
  'sports': 'Sport', 'sport': 'Sport', 'soccer': 'Fotboll', 'football': 'Fotboll',
  'ice hockey': 'Ishockey', 'hockey': 'Ishockey', 'news': 'Nyheter', 'movie': 'Film',
  'movies': 'Film', 'film': 'Film', 'series': 'Serie', 'documentary': 'Dokumentär',
  'entertainment': 'Underhållning', 'kids': 'Barn', 'children': 'Barn', 'music': 'Musik',
  'comedy': 'Komedi', 'drama': 'Drama', 'reality': 'Reality', 'talk': 'Talkshow',
  'handball': 'Handboll', 'tennis': 'Tennis', 'golf': 'Golf', 'equestrian': 'Trav',
  'motor sports': 'Motorsport', 'motorsport': 'Motorsport', 'basketball': 'Basket',
  'action': 'Action', 'thriller': 'Thriller', 'crime': 'Krim', 'lifestyle': 'Livsstil',
  'cooking': 'Mat', 'nature': 'Natur', 'history': 'Historia', 'animation': 'Animerat',
};
String _svGenre(String g) => _genreSv[g.trim().toLowerCase()] ?? g;

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

const _weekdays = ['Mån', 'Tis', 'Ons', 'Tors', 'Fre', 'Lör', 'Sön'];
const _months = ['jan', 'feb', 'mar', 'apr', 'maj', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'];

String _dayLabel(DateTime day, DateTime today) {
  final diff = DateTime(day.year, day.month, day.day)
      .difference(DateTime(today.year, today.month, today.day))
      .inDays;
  final base = '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  return switch (diff) {
    0 => 'Idag, $base',
    -1 => 'Igår, $base',
    1 => 'Imorgon, $base',
    _ => base,
  };
}

class GmGuideScreen extends StatefulWidget {
  const GmGuideScreen({super.key});

  @override
  State<GmGuideScreen> createState() => _GmGuideScreenState();
}

class _GmGuideScreenState extends State<GmGuideScreen> {
  final _client = GetIt.instance<MediaServerClient>();
  final _vScroll = ScrollController();

  List<_Channel> _channels = const [];
  final Map<String, List<_Program>> _programs = {};
  final Set<int> _batchesLoading = {};
  List<String> _groups = const ['Alla'];
  String _group = 'Alla';
  String _category = 'Alla';
  late DateTime _day; // midnatt för vald dag
  late DateTime _viewStart; // vänsterkant i tidslinjen
  _Program? _focused;
  String? _focusedChannelId;
  final _liveNode = FocusNode(debugLabel: 'gm-guide-live');

  /// Kanalen som [_liveNode] hör till, även när listan ändras.
  String? _liveId;
  bool _loading = true;
  Object? _error;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _day = DateTime(now.year, now.month, now.day);
    _viewStart = _snap(now.subtract(const Duration(minutes: 30)));
    GmRegion.changed.addListener(_regionChanged);
    _load();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    GmRegion.changed.removeListener(_regionChanged);
    _tick?.cancel();
    _vScroll.dispose();
    _liveNode.dispose();
    super.dispose();
  }

  DateTime _snap(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute < 30 ? 0 : 30);

  DateTime get _dayEnd => _day.add(const Duration(days: 1));

  String? _region;

  /// Ny region, flik eller kanallista: läs om kanalerna.
  void _regionChanged() {
    if (!mounted) return;
    setState(() {
      if (_region != GmRegion.current) {
        _channels = const [];
        _groups = const ['Alla'];
        _group = 'Alla';
        _focused = null;
        _programs.clear();
        _batchesLoading.clear();
        if (_vScroll.hasClients) _vScroll.jumpTo(0);
      }
      _error = null;
    });
    _load();
  }

  /// En region som inte finns i Polyfin: kanaler och tablå från hubben.
  Future<void> _loadHub(String region) async {
    final all = await GmRegion.channels(region);
    if (!mounted || region != GmRegion.current) return;
    setState(() {
      _region = region;
      _programs.clear();
      _batchesLoading.clear();
      _channels = [
        for (final c in all) _Channel('gm:${c.token}', c.name, '${c.number}', null, c.group, 0, hub: c),
      ];
      _groups = ['Alla', ...{for (final c in all) c.group}];
      if (!_groups.contains(_group)) _group = 'Alla';
      _loading = false;
    });
  }

  Future<void> _load() async {
    await GmRegion.ready();
    final region = GmRegion.current;
    try {
      if (region != 'SE') return await _loadHub(region);
      final groupsFuture = GmHub.enabled
          ? GmHub.instance.groupsByName()
          : Future.value(const <String, String>{});
      final res = await _client.liveTvApi.getChannels(
        fields: 'ImageTags',
        enableTotalRecordCount: false,
        userId: _client.userId,
      );
      final groupMap = await groupsFuture;
      final catchup = GmHub.enabled ? GmHub.instance.catchupDays : const <String, int>{};
      final channels = <_Channel>[];
      for (final raw in (res['Items'] as List? ?? const [])) {
        final m = raw as Map;
        final id = m['Id']?.toString();
        final name = m['Name']?.toString();
        if (id == null || name == null) continue;
        final key = GmHub.norm(name);
        channels.add(_Channel(
          id,
          name,
          m['ChannelNumber']?.toString() ?? '',
          (m['ImageTags'] as Map?)?['Primary'] as String?,
          groupMap[key] ?? '',
          catchup[key] ?? 0,
        ));
      }
      channels.sort((a, b) {
        final c = a.sortNumber.compareTo(b.sortNumber);
        return c != 0 ? c : a.name.compareTo(b.name);
      });
      final present = {for (final c in channels) c.group}..remove('');
      final ordered = [
        ...GmHub.instance.groupOrder.where(present.contains),
        ...present.where((g) => !GmHub.instance.groupOrder.contains(g)),
      ];
      if (!mounted || region != GmRegion.current) return;
      setState(() {
        _region = region;
        _batchesLoading.clear(); // omgångarna räknas från platsen i listan
        _channels = channels;
        _groups = ['Alla', ...ordered];
        if (!_groups.contains(_group)) _group = 'Alla';
        _loading = false;
      });
    } catch (e) {
      if (mounted && region == GmRegion.current) {
        setState(() {
          if (_channels.isEmpty) _error = e;
          _loading = false;
        });
      }
    }
  }

  List<_Channel> get _visible =>
      _group == 'Alla' ? _channels : _channels.where((c) => c.group == _group).toList();

  /// Hämtar dagens program för 30 kanaler i taget, när raderna först byggs.
  void _ensureLoaded(int index) {
    final batch = index ~/ 30;
    if (_batchesLoading.contains(batch)) return;
    _batchesLoading.add(batch);
    final channels = _visible;
    if (channels[index].hub != null) {
      final from = _day.subtract(const Duration(hours: 3));
      final to = _day.add(const Duration(hours: 27));
      for (final c in channels) {
        _programs[c.id] = [
          for (final p in c.hub!.programs)
            if (p.end.isAfter(from) && p.start.isBefore(to)) _Program.hub(c.id, p),
        ];
      }
      return;
    }
    final ids = [
      for (final c in channels.skip(batch * 30).take(30))
        if (!_programs.containsKey(c.id)) c.id,
    ];
    if (ids.isEmpty) return;
    final day = _day;
    Future(() async {
      try {
        final res = await _client.liveTvApi.getGuide(
          startDate: day.subtract(const Duration(hours: 3)),
          endDate: day.add(const Duration(hours: 27)),
          channelIds: ids,
          fields: 'Overview,Genres',
          enableTotalRecordCount: false,
          enableImages: true,
          enableUserData: false,
          userId: _client.userId,
        );
        if (day != _day) return; // dagen bytt medan vi hämtade
        for (final id in ids) {
          _programs[id] = [];
        }
        for (final raw in (res['Items'] as List? ?? const [])) {
          final p = _Program.fromJson(Map<String, dynamic>.from(raw as Map));
          (_programs[p.channelId] ??= []).add(p);
        }
        for (final id in ids) {
          _programs[id]!.sort((a, b) => a.start.compareTo(b.start));
        }
        if (mounted) setState(() {});
      } catch (_) {
        _batchesLoading.remove(batch); // försök igen nästa gång raden byggs
      }
    });
  }

  void _setDay(DateTime day) {
    final now = DateTime.now();
    final isToday = day == DateTime(now.year, now.month, now.day);
    setState(() {
      _day = day;
      _programs.clear();
      _batchesLoading.clear();
      _focused = null;
      _viewStart = isToday
          ? _snap(now.subtract(const Duration(minutes: 30)))
          : day.add(const Duration(hours: 18));
    });
  }

  void _jumpToLive() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_day != today) _setDay(today);
    setState(() {
      _viewStart = _snap(now.subtract(const Duration(minutes: 30)));
      _liveId = _visible.firstOrNull?.id;
    });
    if (_vScroll.hasClients) _vScroll.jumpTo(0);
    // Två bildrutor: först byggs raderna om, sedan finns noden att fokusera.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_liveNode.context != null) _liveNode.requestFocus();
      });
    });
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = [for (var d = -7; d <= 6; d++) today.add(Duration(days: d))];
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0E1C2B),
        child: SizedBox(
          width: 380,
          height: 460,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (final d in days)
                ListTile(
                  autofocus: d == _day,
                  selected: d == _day,
                  selectedColor: _accent,
                  textColor: Colors.white,
                  title: Text(_dayLabel(d, today), style: const TextStyle(fontSize: 18)),
                  onTap: () => Navigator.of(ctx).pop(d),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != _day) _setDay(picked);
  }

  /// Håll det markerade programmet inom tidsfönstret.
  void _onProgramFocus(_Channel c, _Program p) {
    final viewEnd = _viewStart.add(const Duration(minutes: _windowMin));
    var start = _viewStart;
    if (p.start.isBefore(_viewStart) && !p.end.isAfter(_viewStart.add(const Duration(minutes: 15)))) {
      start = _snap(p.start);
    } else if (!p.start.isBefore(viewEnd.subtract(const Duration(minutes: 20)))) {
      start = _snap(p.start.subtract(const Duration(minutes: 30)));
    }
    if (start.isBefore(_day.subtract(const Duration(hours: 1)))) start = _day.subtract(const Duration(hours: 1));
    setState(() {
      _focused = p;
      _focusedChannelId = c.id;
      _viewStart = start;
    });
  }

  void _openProgram(_Channel c, _Program p) {
    final now = DateTime.now();
    if (p.isOnAt(now)) {
      final hub = c.hub;
      if (hub != null) {
        unawaited(GmRegionPlayer.open(context, region: GmRegion.current, token: hub.token, name: hub.name));
        return;
      }
      context.push(Destinations.liveTvChannel(c.id));
      return;
    }
    if (p.isPastAt(now) && c.hub == null) {
      final url = GmHub.instance.catchupUrl(c.name, p.start, p.end);
      if (url != null) {
        GmCatchupScreen.open(context,
            url: url, title: p.name, channelName: c.name, start: p.start, end: p.end);
        return;
      }
    }
    final msg = p.isPastAt(now)
        ? (c.catchupDays > 0 ? 'Programmet är för gammalt för catch-up.' : 'Kanalen har ingen catch-up.')
        : 'Programmet börjar ${_hhmm(p.start)}.';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Hubbens tider då kanalen bara visar en platshållare.
  List<(DateTime, DateTime)>? _offAir(_Channel c) => c.hub?.offAir ?? GmHub.instance.offAirOf(c.name);

  String? _logo(_Channel c) => c.hub != null
      ? (c.hub!.logo.isEmpty ? null : c.hub!.logo)
      : GmHub.instance.logoOf(c.name) ?? _polyfinLogo(c);

  /// Bara för kanaler som hubben saknar, eller när den inte svarar.
  String? _polyfinLogo(_Channel c) => c.logoTag == null
      ? null
      : _client.imageApi.getPrimaryImageUrl(c.id, maxHeight: 80, tag: c.logoTag);

  @override
  Widget build(BuildContext context) {
    final onTop = gmOnTop(context);
    if (_loading) {
      return const Scaffold(backgroundColor: _bg, body: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return Scaffold(
        backgroundColor: _bg,
        body: Center(
          child: Text('Kunde inte hämta kanalerna: $_error',
              style: const TextStyle(color: Colors.white, fontSize: 20)),
        ),
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final visible = _visible;
    final focusedChannel = visible.where((c) => c.id == _focusedChannelId).firstOrNull;

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 16, 32, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Samma menyrad som Live-start och Sport: dag, live, grupper och kategorier.
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0x99203448),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    // "Båda": flikarna Sverige och Spanien först i raden
                    if (GmRegion.tabs.isNotEmpty) ...[
                      for (final code in GmRegion.tabs) ...[
                        _Button(
                          label: GmRegion.name(code),
                          selected: code == GmRegion.current,
                          onPressed: () => GmRegion.pickTab(code),
                        ),
                        const SizedBox(width: 4),
                      ],
                      const _Divider(),
                    ],
                    _Button(label: _dayLabel(_day, today), icon: Icons.calendar_today, onPressed: _pickDay),
                    const SizedBox(width: 4),
                    _Button(label: 'Hoppa till Live', icon: Icons.live_tv, onPressed: _jumpToLive),
                    const _Divider(),
                    for (final g in _groups) ...[
                      _Button(
                        label: g,
                        selected: g == _group,
                        onPressed: () => setState(() {
                          _group = g;
                          _batchesLoading.clear();
                          if (_vScroll.hasClients) _vScroll.jumpTo(0);
                        }),
                      ),
                      const SizedBox(width: 4),
                    ],
                    const _Divider(),
                    for (final cat in _categoryNames) ...[
                      _Button(
                        label: cat == 'Alla' ? 'Alla kategorier' : cat,
                        selected: cat == _category,
                        onPressed: () => setState(() => _category = cat),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final gridW = box.maxWidth - _chanW;
                    final ppm = gridW / _windowMin;
                    final nowX = now.difference(_viewStart).inSeconds / 60 * ppm;
                    return Stack(
                      children: [
                        Column(
                          children: [
                            _TimeHeader(viewStart: _viewStart, ppm: ppm, width: gridW),
                            const SizedBox(height: 4),
                            Expanded(
                              child: GmStableList(
                                controller: _vScroll,
                                extent: _rowH + 4,
                                ids: [for (final c in visible) c.id],
                                itemBuilder: (context, i) {
                                  final c = visible[i];
                                  if (!_programs.containsKey(c.id)) _ensureLoaded(i);
                                  return _GuideRow(
                                    channel: c,
                                    logoUrl: _logo(c),
                                    programs: _programs[c.id],
                                    offAir: _offAir(c),
                                    viewStart: _viewStart,
                                    ppm: ppm,
                                    gridW: gridW,
                                    now: now,
                                    category: _category,
                                    liveNode: c.id == _liveId && _day == today ? _liveNode : null,
                                    autofocusLive: i == 0 && _focused == null && _day == today && onTop,
                                    onFocus: (p) => _onProgramFocus(c, p),
                                    onPressed: (p) => _openProgram(c, p),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                        if (nowX >= 0 && nowX <= gridW)
                          Positioned(
                            left: _chanW + nowX - 1,
                            top: 14,
                            bottom: 0,
                            child: IgnorePointer(
                              child: Container(width: 2, color: Colors.white70),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 132,
                child: _InfoPanel(
                  program: _focused,
                  channel: focusedChannel,
                  now: now,
                  offAir: _focused != null && focusedChannel != null &&
                      _placeholders(_programs[focusedChannel.id] ?? const [], _offAir(focusedChannel), now).contains(_focused!.id),
                  logoUrl: focusedChannel == null ? null : _logo(focusedChannel),
                  guide: _focused == null || focusedChannel == null
                      ? null
                      : _focused!.image.isNotEmpty
                      ? _focused!.image
                      : GmRegion.imageOf(focusedChannel.name, _focused!.name, _focused!.start),
                  imageUrl: _focused != null && _focused!.image.isNotEmpty
                      ? _focused!.image
                      : _focused?.imageTag == null
                      ? null
                      : _client.imageApi
                          .getPrimaryImageUrl(_focused!.id, maxWidth: 480, tag: _focused!.imageTag),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Id för programmen som är platshållare ("Sändningsuppehåll"). Hubben avgör, men skickar bara tider från nu och
/// framåt: tidigare program räknas när de heter likadant som en platshållare på samma kanal.
Set<String> _placeholders(List<_Program> programs, List<(DateTime, DateTime)>? offAir, DateTime now) {
  if (offAir == null || offAir.isEmpty) return const {};
  final names = {
    for (final p in programs)
      if (GmHub.isPlaceholder(offAir, p.start, p.end, now)) p.name,
  };
  return {
    for (final p in programs)
      if (GmHub.isPlaceholder(offAir, p.start, p.end, now) || (p.isPastAt(now) && names.contains(p.name))) p.id,
  };
}

class _TimeHeader extends StatelessWidget {
  final DateTime viewStart;
  final double ppm;
  final double width;
  const _TimeHeader({required this.viewStart, required this.ppm, required this.width});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 22,
    child: Row(
      children: [
        const SizedBox(width: _chanW),
        SizedBox(
          width: width,
          child: ClipRect(
            child: Stack(
              children: [
                for (var m = 0; m <= _windowMin; m += 30)
                  Positioned(
                    left: m * ppm,
                    top: 0,
                    child: Text(_hhmm(viewStart.add(Duration(minutes: m))),
                        style: const TextStyle(color: _muted, fontSize: 15)),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// Kanalen längst till vänster i tablåraden: logga (annars namnet som textlogga) och namn.
class GmGuideChannel extends StatelessWidget {
  final String name;
  final String? logoUrl;
  const GmGuideChannel({super.key, required this.name, required this.logoUrl});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 60,
        height: 34,
        child: logoUrl != null
            ? BoundedNetworkImage(
                imageUrl: logoUrl!, fit: BoxFit.contain, maxWidth: 120, errorBuilder: (_, _, _) => GmTextLogo(name))
            : GmTextLogo(name),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
      ),
    ],
  );
}

class _GuideRow extends StatelessWidget {
  final _Channel channel;
  final String? logoUrl;
  final List<_Program>? programs;
  final List<(DateTime, DateTime)>? offAir;
  final DateTime viewStart;
  final double ppm;
  final double gridW;
  final DateTime now;
  final String category;
  final FocusNode? liveNode;
  final bool autofocusLive;
  final void Function(_Program) onFocus;
  final void Function(_Program) onPressed;

  const _GuideRow({
    required this.channel,
    required this.logoUrl,
    required this.programs,
    required this.offAir,
    required this.viewStart,
    required this.ppm,
    required this.gridW,
    required this.now,
    required this.category,
    required this.liveNode,
    required this.autofocusLive,
    required this.onFocus,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    // Rendera ett fönster till vänster och höger om det synliga så att piltangenterna når grannar.
    final from = viewStart.subtract(const Duration(minutes: _windowMin));
    final to = viewStart.add(const Duration(minutes: _windowMin * 2));
    final list = programs;
    final empty = _placeholders(list ?? const [], offAir, now);
    final emptyText = GmHub.emptyText(ppv: channel.group == 'PPV' || GmHub.instance.isPpv(channel.name));
    final seen = <String>{};
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Container(
            width: _chanW - 6,
            height: _rowH,
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(color: _rowBg, borderRadius: BorderRadius.circular(6)),
            child: GmGuideChannel(name: channel.name, logoUrl: logoUrl),
          ),
          SizedBox(
            width: gridW,
            height: _rowH,
            child: ClipRect(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (list == null)
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(color: _rowBg, borderRadius: BorderRadius.circular(6)),
                      ),
                    )
                  else if (list.isEmpty)
                    Positioned.fill(
                      child: _Block(
                        program: null,
                        label: emptyText,
                        state: _BlockState.future,
                        textInset: 0,
                        now: now,
                        dimmed: false,
                        catchup: false,
                        onFocus: () {},
                        onPressed: () {},
                      ),
                    )
                  else
                    for (final p in list)
                      if (p.end.isAfter(from) && p.start.isBefore(to))
                        Positioned(
                          key: seen.add(p.id) ? ValueKey(p.id) : null,
                          left: p.start.difference(viewStart).inSeconds / 60 * ppm,
                          width: (p.end.difference(p.start).inSeconds / 60 * ppm - 3).clamp(4.0, double.infinity),
                          top: 0,
                          bottom: 0,
                          child: _Block(
                            focusNode: p.isOnAt(now) ? liveNode : null,
                            program: p,
                            label: empty.contains(p.id) ? emptyText : p.name,
                            showProgress: !empty.contains(p.id),
                            state: p.isPastAt(now)
                                ? _BlockState.past
                                : p.isOnAt(now)
                                    ? _BlockState.live
                                    : _BlockState.future,
                            textInset: p.start.isBefore(viewStart)
                                ? viewStart.difference(p.start).inSeconds / 60 * ppm
                                : 0,
                            now: now,
                            autofocus: autofocusLive && p.isOnAt(now),
                            dimmed: category != 'Alla' && !p.cats.contains(category),
                            catchup: channel.hub == null &&
                                channel.catchupDays > 0 &&
                                p.isPastAt(now) &&
                                GmHub.instance.catchupUrl(channel.name, p.start, p.end) != null,
                            onFocus: () => onFocus(p),
                            onPressed: () => onPressed(p),
                          ),
                        ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _BlockState { past, live, future }

class _Block extends StatefulWidget {
  final _Program? program;
  final String label;
  final _BlockState state;
  final double textInset;
  final DateTime now;
  final bool autofocus;
  final bool dimmed;
  final bool catchup;
  final bool showProgress;
  final FocusNode? focusNode;
  final VoidCallback onFocus;
  final VoidCallback onPressed;

  const _Block({
    this.focusNode,
    required this.program,
    required this.label,
    required this.state,
    required this.textInset,
    required this.now,
    required this.dimmed,
    required this.catchup,
    required this.onFocus,
    required this.onPressed,
    this.autofocus = false,
    this.showProgress = true,
  });

  @override
  State<_Block> createState() => _BlockStateW();
}

class _BlockStateW extends State<_Block> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final bg = _focused
        ? _focus
        : switch (w.state) {
            _BlockState.past => _past,
            _BlockState.live => _future,
            _BlockState.future => _future,
          };
    final fg = _focused || w.state == _BlockState.past ? const Color(0xFF0A1420) : Colors.white;
    return Opacity(
      opacity: w.dimmed && !_focused ? 0.35 : 1,
      child: InkWell(
        focusNode: w.focusNode,
        autofocus: w.autofocus,
        borderRadius: BorderRadius.circular(6),
        onTap: w.onPressed,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) {
            w.onFocus();
            Scrollable.ensureVisible(context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                duration: const Duration(milliseconds: 120));
            Scrollable.ensureVisible(context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                duration: const Duration(milliseconds: 120));
          }
        },
        child: Container(
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(left: 10 + w.textInset, right: 6),
                child: Row(
                  children: [
                    if (w.catchup) ...[
                      Icon(Icons.replay, size: 16, color: fg),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                      child: Text(w.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              if (w.state == _BlockState.live && w.program != null && w.showProgress)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: w.program!.progressAt(w.now),
                    minHeight: 4,
                    backgroundColor: Colors.white24,
                    color: _focused ? const Color(0xFF0A1420) : _accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  final _Program? program;
  final _Channel? channel;
  final DateTime now;
  final String? imageUrl;

  /// Guidens bildadress, som avgör om bilden är en allmän arkivbild.
  final String? guide;
  final String? logoUrl;

  /// Programmet är en platshållare: bara kanalen och tiden visas.
  final bool offAir;
  const _InfoPanel({
    required this.program,
    required this.channel,
    required this.now,
    required this.imageUrl,
    required this.guide,
    required this.logoUrl,
    required this.offAir,
  });

  @override
  Widget build(BuildContext context) {
    final p = program;
    if (p == null) return const SizedBox.shrink();
    final live = p.isOnAt(now) && !offAir;
    final tags = <String>[
      ...p.genres.map(_svGenre).toSet().take(2),
      if (p.season != null) 'Säsong ${p.season}',
      if (p.episode != null) 'Avsnitt ${p.episode}',
    ];
    final when = offAir
        ? '${_hhmm(p.start)}–${_hhmm(p.end)}'
        : live
        ? 'Startade ${_hhmm(p.start)} · ${p.end.difference(now).inMinutes} min kvar'
        : p.isPastAt(now)
            ? 'Sändes ${_hhmm(p.start)}–${_hhmm(p.end)}'
            : 'Startar ${_hhmm(p.start)}';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (imageUrl != null || offAir)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 132 * 16 / 9,
              height: 132,
              child: GmProgramPicture(
                guide: offAir ? null : guide,
                url: offAir ? null : imageUrl,
                logo: logoUrl,
                name: channel?.name ?? '',
                maxWidth: 480,
              ),
            ),
          ),
        if (imageUrl != null || offAir) const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(offAir
                      ? GmHub.emptyText(ppv: channel?.group == 'PPV' || GmHub.instance.isPpv(channel?.name ?? ''))
                      : p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text('$when${channel != null ? ' · ${channel!.name}' : ''}',
                        style: const TextStyle(color: _muted, fontSize: 16)),
                  ),
                  if (live) const _Tag(text: '● LIVE', color: _live),
                  if (!offAir)
                    for (final t in tags) _Tag(text: t, color: _chip),
                ],
              ),
              if (p.overview != null && !offAir) ...[
                const SizedBox(height: 6),
                Expanded(
                  child: _AutoScroll(
                    key: ValueKey(p.id),
                    child: Text(p.overview!,
                        style: const TextStyle(color: Color(0xFFDCE6EE), fontSize: 16, height: 1.35)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  const _Tag({required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
    child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
  );
}

class _Button extends StatefulWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onPressed;
  const _Button({
    required this.label,
    required this.onPressed,
    this.icon,
    this.selected = false,
  });

  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final fg = w.selected ? const Color(0xFF0A1420) : Colors.white;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: w.onPressed,
      onFocusChange: (f) => setState(() => _focused = f),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: w.selected ? const Color(0xFFE9F1F7) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _focused ? Colors.white : Colors.transparent, width: 2.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (w.icon != null) ...[Icon(w.icon, size: 16, color: fg), const SizedBox(width: 6)],
            Text(w.label,
                style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _AutoScroll extends StatefulWidget {
  final Widget child;
  const _AutoScroll({super.key, required this.child});

  @override
  State<_AutoScroll> createState() => _AutoScrollState();
}

class _AutoScrollState extends State<_AutoScroll> {
  final _ctrl = ScrollController();
  bool _alive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loop());
  }

  Future<void> _loop() async {
    while (_alive) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!_alive || !_ctrl.hasClients) return;
      final max = _ctrl.position.maxScrollExtent;
      if (max <= 0) return;
      final ms = (max / 25 * 1000).clamp(2000, 40000).toInt();
      await _ctrl.animateTo(max, duration: Duration(milliseconds: ms), curve: Curves.linear);
      if (!_alive) return;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!_alive || !_ctrl.hasClients) return;
      _ctrl.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _alive = false;
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: _ctrl,
    physics: const NeverScrollableScrollPhysics(),
    child: widget.child,
  );
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    color: const Color(0x55FFFFFF),
  );
}
