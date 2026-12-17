// Goldenmonkey: Live TV-start.
//
// Överst programbild och info för vald kanal, sedan grupper (från hubben),
// en kanalremsa med nu/sedan och förlopp, och "Populärt på TV just nu".
// Allt hämtas från Polyfin (kanaler + guide); hubben ger bara grupperna.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:server_core/server_core.dart';

import '../ui/navigation/destinations.dart';
import '../ui/widgets/bounded_network_image.dart';
import 'gm_ui.dart';
import 'gm_hub.dart';
import 'gm_login_screen.dart';
import 'gm_region.dart';
import 'gm_region_player.dart';
import 'gm_hero.dart';
import 'gm_stable_list.dart';
import 'gm_stock.dart';

const _bg = Color(0xFF06101A);
const _card = Color(0xE61E4868);
const _muted = Color(0xFFB9C9D6);
const _accent = Color(0xFF4FD1C5);
const _chip = Color(0xD9285A7D);

class _Channel {
  final String id;
  final String name;
  final String number;
  final String? logoTag;
  final String group;

  /// Kanal som spelas direkt från hubben (Spanien), med egen logga.
  final String? token;
  final String logo;
  _Channel(this.id, this.name, this.number, this.logoTag, this.group, {this.token, this.logo = '', this.offAir = const []});

  /// Platshållartiderna för en kanal från hubben. Polyfins kanaler slås upp på namnet.
  final List<(DateTime, DateTime)> offAir;

  bool isOffAir(DateTime t) =>
      token != null ? GmHub.offAirAt(offAir, t) : GmHub.instance.isOffAir(name, t);

  bool get isPpv => group == 'PPV' || GmHub.instance.isPpv(name);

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
  final bool isSeries;
  final int? year;

  /// Bildens adress för program som kommer från hubben.
  final String image;

  _Program.hub(this.channelId, GmHubProgram p)
    : id = '$channelId ${p.start.millisecondsSinceEpoch}',
      name = p.title,
      episodeTitle = null,
      start = p.start,
      end = p.end,
      overview = p.desc.isEmpty ? null : p.desc,
      genres = const [],
      imageTag = null,
      season = null,
      episode = null,
      isSeries = false,
      year = null,
      image = p.image;

  _Program.fromJson(Map<String, dynamic> j)
    : id = j['Id']?.toString() ?? '',
      channelId = j['ChannelId']?.toString() ?? '',
      name = j['Name'] as String? ?? '',
      episodeTitle = j['EpisodeTitle'] as String?,
      start = DateTime.parse(j['StartDate'] as String).toLocal(),
      end = DateTime.parse(j['EndDate'] as String).toLocal(),
      overview = j['Overview'] as String?,
      genres = [for (final g in (j['Genres'] as List? ?? const [])) g.toString()],
      imageTag = (j['ImageTags'] as Map?)?['Primary'] as String?,
      season = (j['ParentIndexNumber'] as num?)?.toInt(),
      episode = (j['IndexNumber'] as num?)?.toInt(),
      isSeries = j['IsSeries'] == true,
      year = (j['ProductionYear'] as num?)?.toInt(),
      image = '';

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);

  double progressAt(DateTime t) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }

}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class GmLiveHomeScreen extends StatefulWidget {
  const GmLiveHomeScreen({super.key});

  @override
  State<GmLiveHomeScreen> createState() => _GmLiveHomeScreenState();
}

class _GmLiveHomeScreenState extends State<GmLiveHomeScreen> {
  final _client = GetIt.instance<MediaServerClient>();
  List<_Channel> _channels = const [];
  final Map<String, List<_Program>> _programs = {};
  /// Kanaler vars tablå hämtas just nu (så att samma kanal inte begärs två gånger).
  final Set<String> _fetching = {};
  List<String> _groups = const ['Alla'];
  String _group = 'Alla';
  String? _focusedChannelId;
  bool _loading = true;
  Object? _error;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    GmRegion.changed.addListener(_regionChanged);
    _load();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      setState(() {});
      // Loggor och platshållartider, högst var tionde minut
      if (GmHub.enabled) unawaited(GmHub.instance.groupsByName());
      if (_region == 'SE') _loadImages();
    });
  }

  @override
  void dispose() {
    GmRegion.changed.removeListener(_regionChanged);
    _tick?.cancel();
    super.dispose();
  }

  String? _region;

  /// Ny region, flik eller kanallista: läs om kanalerna.
  void _regionChanged() {
    if (!mounted) return;
    setState(() {
      if (_region != GmRegion.current) {
        _channels = const [];
        _groups = const ['Alla'];
        _group = 'Alla';
        _focusedChannelId = null;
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
      _channels = [
        for (final c in all)
          _Channel('gm:${c.token}', c.name, '${c.number}', null, c.group, token: c.token, logo: c.logo, offAir: c.offAir),
      ];
      for (final c in all) {
        _programs['gm:${c.token}'] = [for (final p in c.programs) _Program.hub('gm:${c.token}', p)];
      }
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
      _loadImages();
      final groupsFuture = GmHub.enabled
          ? GmHub.instance.groupsByName()
          : Future.value(const <String, String>{});
      final res = await _client.liveTvApi.getChannels(
        fields: 'ImageTags',
        enableTotalRecordCount: false,
        userId: _client.userId,
      );
      final groupMap = await groupsFuture;
      final channels = <_Channel>[];
      for (final raw in (res['Items'] as List? ?? const [])) {
        final m = raw as Map;
        final id = m['Id']?.toString();
        final name = m['Name']?.toString();
        if (id == null || name == null) continue;
        channels.add(_Channel(
          id,
          name,
          m['ChannelNumber']?.toString() ?? '',
          (m['ImageTags'] as Map?)?['Primary'] as String?,
          groupMap[GmHub.norm(name)] ?? '',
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
        _channels = channels;
        _groups = ['Alla', ...ordered];
        if (!_groups.contains(_group)) _group = 'Alla';
        _loading = false;
      });
      await _loadPrograms(after: 59);
    } catch (e) {
      if (mounted && region == GmRegion.current) {
        setState(() {
          // Det som redan visas får stå kvar om en omläsning misslyckas.
          if (_channels.isEmpty) _error = e;
          _loading = false;
        });
      }
    }
  }

  List<_Channel> get _visible =>
      _group == 'Alla' ? _channels : _channels.where((c) => c.group == _group).toList();

  /// Program, nu och några timmar framåt, för kanalerna runt [center] i den synliga
  /// listan ([before] bakåt, [after] framåt). Hoppar över kanaler som redan är hämtade
  /// eller håller på att hämtas, och hämtar högst 30 kanaler per anrop. En misslyckad
  /// omgång markerar inget som hämtat, så kanalerna försöker igen nästa gång.
  Future<void> _loadPrograms({int center = 0, int before = 8, int after = 24}) async {
    final visible = _visible;
    if (visible.isEmpty) return;
    final from = (center - before).clamp(0, visible.length);
    final to = (center + after + 1).clamp(0, visible.length);
    final ids = [
      for (final c in visible.sublist(from, to))
        if (c.token == null && !_programs.containsKey(c.id) && !_fetching.contains(c.id)) c.id,
    ];
    if (ids.isEmpty) return;
    _fetching.addAll(ids);
    final now = DateTime.now();
    for (var i = 0; i < ids.length; i += 30) {
      final batch = ids.sublist(i, (i + 30).clamp(0, ids.length));
      try {
        final res = await _client.liveTvApi.getGuide(
          startDate: now.subtract(const Duration(hours: 4)),
          endDate: now.add(const Duration(hours: 6)),
          channelIds: batch,
          fields: 'Overview,Genres',
          enableTotalRecordCount: false,
          enableImages: true,
          enableUserData: false,
          userId: _client.userId,
        );
        final got = <String, List<_Program>>{for (final id in batch) id: []};
        for (final raw in (res['Items'] as List? ?? const [])) {
          final p = _Program.fromJson(Map<String, dynamic>.from(raw as Map));
          got[p.channelId]?.add(p);
        }
        for (final list in got.values) {
          list.sort((a, b) => a.start.compareTo(b.start));
        }
        _programs.addAll(got);
      } catch (_) {
        // Inte markerade som hämtade: kanalerna försöker igen när de får fokus.
      } finally {
        _fetching.removeAll(batch);
      }
      if (mounted) setState(() {});
    }
  }

  /// Programmet som sänds, eller null när hubben säger att kanalen bara visar en platshållare.
  _Program? _nowOn(_Channel c, DateTime t) {
    if (c.isOffAir(t)) return null;
    for (final p in _programs[c.id] ?? const <_Program>[]) {
      if (p.isOnAt(t)) return p;
    }
    return null;
  }

  _Program? _nextOn(String channelId, DateTime t) {
    for (final p in _programs[channelId] ?? const <_Program>[]) {
      if (!p.start.isBefore(t)) return p;
    }
    return null;
  }

  String? _programImage(_Program? p, {int maxWidth = 1280}) {
    if (p != null && p.image.isNotEmpty) return p.image;
    if (p == null || p.imageTag == null) return null;
    return _client.imageApi.getPrimaryImageUrl(p.id, maxWidth: maxWidth, tag: p.imageTag);
  }

  /// Guidens bildadress för programmet, eller null.
  String? _guideImage(_Channel c, _Program p) =>
      p.image.isNotEmpty ? p.image : GmRegion.imageOf(c.name, p.name, p.start);

  void _loadImages() => unawaited(GmRegion.loadImages().then((changed) {
    if (changed && mounted) setState(() {});
  }));

  String? _channelLogo(_Channel c) => c.logo.isNotEmpty
      ? c.logo
      : GmHub.instance.logoOf(c.name) ?? _polyfinLogo(c);

  /// Bara för kanaler som hubben saknar, eller när den inte svarar.
  String? _polyfinLogo(_Channel c) => c.logoTag == null
      ? null
      : _client.imageApi.getPrimaryImageUrl(c.id, maxHeight: 120, tag: c.logoTag);

  void _play(_Channel c) {
    final token = c.token;
    if (token != null) {
      unawaited(GmRegionPlayer.open(context, region: GmRegion.current, token: token, name: c.name));
    } else {
      context.push(Destinations.liveTvChannel(c.id));
    }
  }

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
    final visible = _visible;
    final focused = visible.firstWhere(
      (c) => c.id == _focusedChannelId,
      orElse: () => visible.isNotEmpty ? visible.first : _Channel('', '', '', null, ''),
    );
    final heroProgram = focused.id.isEmpty ? null : _nowOn(focused, now);
    final popular = <(_Channel, _Program)>[
      for (final c in visible.take(60))
        if (_nowOn(c, now) case final p? when p.imageTag != null || p.image.isNotEmpty) (c, p),
    ].take(15).toList();

    return Scaffold(
      backgroundColor: _bg,
      body: Stack(
        children: [
          Positioned.fill(child: GmHeroBackdrop(
            empty: heroProgram == null || (focused.token == null && !GmRegion.imagesReady),
            guide: heroProgram == null ? null : _guideImage(focused, heroProgram),
            reserve: heroProgram == null || heroProgram.image.isNotEmpty ? null : _programImage(heroProgram),
            logo: _channelLogo(focused),
            name: focused.name,
          )),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Menyraden överst i mitten, som Sappas Apple TV-app.
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0x99203448),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: const Color(0x33FFFFFF)),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // "Båda": flikarna Sverige och Spanien först i raden
                          if (GmRegion.tabs.isNotEmpty) ...[
                            for (final code in GmRegion.tabs) ...[
                              _Pill(
                                key: ValueKey('flik-$code'),
                                label: GmRegion.name(code),
                                selected: code == GmRegion.current,
                                onPressed: () => GmRegion.pickTab(code),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Container(
                                width: 1,
                                height: 22,
                                margin: const EdgeInsets.symmetric(horizontal: 10),
                                color: const Color(0x55FFFFFF)),
                          ],
                          // Nycklarna håller kvar markeringen på samma knapp när gruppnamnen byts
                          for (final g in _groups) ...[
                            _Pill(
                              key: ValueKey('grupp-$g'),
                              label: g,
                              selected: g == _group,
                              onPressed: () {
                                setState(() {
                                  _group = g;
                                  _focusedChannelId = null;
                                });
                                _loadPrograms(after: 59);
                              },
                            ),
                            const SizedBox(width: 4),
                          ],
                          _Pill(
                            key: const ValueKey('tabla'),
                            label: 'Tablå',
                            selected: false,
                            onPressed: () => context.push(Destinations.liveTvTabla),
                          ),
                          // På mobil finns ingen sidomeny: Sport och PPV nås härifrån
                          if (_narrow(context)) ...[
                            const SizedBox(width: 4),
                            _Pill(label: 'Sport', selected: false, onPressed: () => context.push(Destinations.liveTvSport)),
                            const SizedBox(width: 4),
                            _Pill(label: 'PPV', selected: false, onPressed: () => context.push(Destinations.liveTvPpv)),
                          ],
                          const SizedBox(width: 4),
                          _Pill(
                            key: const ValueKey('konto'),
                            label: 'Konto',
                            selected: false,
                            onPressed: () => GmAccountScreen.open(context),
                          ),
                        ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(_pad(context), 12, _pad(context), 0),
                  child: SizedBox(
                    height: 170,
                    child: _Hero(
                        channel: focused, program: heroProgram, now: now, loaded: _programs.containsKey(focused.id)),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(_pad(context), 0, 0, 32),
                    children: [
                      _SnapRow(
                        key: ValueKey('kanaler-$_region'),
                        height: (w) => w * 0.62 + 16,
                        perView: _narrow(context) ? 2.5 : 6.5,
                        gap: 12,
                        ids: [for (final c in visible) c.id],
                        itemBuilder: (i, width, onFocused) {
                          final c = visible[i];
                          return _ChannelCard(
                            width: width,
                            channel: c,
                            logoUrl: _channelLogo(c),
                            now: _nowOn(c, now),
                            next: _nextOn(c.id, now),
                            loaded: _programs.containsKey(c.id),
                            time: now,
                            autofocus: i == 0 && onTop,
                            onFocus: () {
                              onFocused();
                              if (_focusedChannelId != c.id) setState(() => _focusedChannelId = c.id);
                              _loadPrograms(center: i);
                            },
                            onPressed: () => _play(c),
                          );
                        },
                      ),
                      if (popular.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        const Text('Populärt på TV just nu',
                            style: TextStyle(color: _muted, fontSize: 24, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 10),
                        _SnapRow(
                          key: ValueKey('populart-$_region'),
                          height: (w) => w * 9 / 16 + 62,
                          perView: _narrow(context) ? 1.5 : 4.5,
                          gap: 16,
                          ids: [for (final (c, _) in popular) c.id],
                          itemBuilder: (i, width, onFocused) {
                            final (c, p) = popular[i];
                            return _ProgramCard(
                              width: width,
                              channel: c,
                              program: p,
                              imageUrl: _programImage(p, maxWidth: 640),
                              guide: _guideImage(c, p),
                              logoUrl: _channelLogo(c),
                              now: now,
                              onFocus: () {
                                onFocused();
                                if (_focusedChannelId != c.id) setState(() => _focusedChannelId = c.id);
                              },
                              onPressed: () => _play(c),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  final _Channel channel;
  final _Program? program;
  final DateTime now;

  /// Tablån är hämtad (då betyder program == null att kanalen saknar program)
  final bool loaded;

  const _Hero({required this.channel, required this.program, required this.now, required this.loaded});

  @override
  Widget build(BuildContext context) {
    final p = program;
    // Som Sappa: titel, tid, märken (serie, genre, år, säsong, avsnitt) och beskrivning.
    final tags = <String>[
      if (p != null && p.isSeries) 'Serie',
      if (p != null) ...p.genres.map(_svGenre).toSet().where((g) => g != 'Serie').take(2),
      if (p?.year != null) '${p!.year}',
      if (p?.season != null) 'Säsong ${p!.season}',
      if (p?.episode != null) 'Avsnitt ${p!.episode}',
    ];
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            gmStripLive(p?.name ?? channel.name),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _accent, fontSize: 38, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Text(
                p == null ? (loaded ? (channel.isPpv ? 'Ingen sändning' : 'Ingen tablå just nu') : '') : '${channel.name}   ${_hhmm(p.start)}–${_hhmm(p.end)}',
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
              ),
              if (p != null) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 180,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: p.progressAt(now),
                      minHeight: 4,
                      backgroundColor: Colors.white24,
                      color: _accent,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(_left(p, now, long: true),
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [for (final t in tags) _Tag(text: t, color: _chip)],
            ),
          ],
          if (p?.overview != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 17 * 1.3 * 2 + 2,
              child: _AutoScroll(
                key: ValueKey(p!.id),
                axis: Axis.vertical,
                child: Text(
                  p.overview!,
                  style: const TextStyle(color: Color(0xFFDCE6EE), fontSize: 17, height: 1.3),
                ),
              ),
            ),
          ],
        ],
      ),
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
    child: Text(text,
        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
  );
}

class _Focusable extends StatefulWidget {
  final Widget Function(bool focused) builder;
  final VoidCallback onPressed;
  final VoidCallback? onFocus;
  final bool autofocus;
  final BorderRadius radius;

  const _Focusable({
    required this.builder,
    required this.onPressed,
    this.onFocus,
    this.autofocus = false,
    this.radius = const BorderRadius.all(Radius.circular(14)),
  });

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => InkWell(
    autofocus: widget.autofocus,
    borderRadius: widget.radius,
    onTap: widget.onPressed,
    onFocusChange: (f) {
      setState(() => _focused = f);
      if (f) {
        widget.onFocus?.call();
        Scrollable.ensureVisible(context,
            alignment: 0.1, duration: const Duration(milliseconds: 150));
      }
    },
    child: widget.builder(_focused),
  );
}

class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  const _Pill({super.key, required this.label, required this.selected, required this.onPressed});

  @override
  Widget build(BuildContext context) => _Focusable(
    radius: BorderRadius.circular(22),
    onPressed: onPressed,
    builder: (focused) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFE9F1F7) : Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 3),
      ),
      child: Text(label,
          style: TextStyle(
              color: selected ? const Color(0xFF0A1420) : Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
    ),
  );
}

class _ChannelCard extends StatelessWidget {
  final double width;
  final _Channel channel;
  final String? logoUrl;
  final _Program? now;
  final _Program? next;
  /// Tablån är hämtad (då betyder now == null att kanalen saknar program)
  final bool loaded;
  final DateTime time;
  final bool autofocus;
  final VoidCallback onFocus;
  final VoidCallback onPressed;

  const _ChannelCard({
    required this.width,
    required this.channel,
    required this.logoUrl,
    required this.now,
    required this.next,
    required this.loaded,
    required this.time,
    required this.autofocus,
    required this.onFocus,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final n = now;
    final x = next;
    return _Focusable(
      autofocus: autofocus,
      onFocus: onFocus,
      onPressed: onPressed,
      builder: (focused) => AnimatedScale(
        scale: focused ? 1.06 : 1,
        duration: const Duration(milliseconds: 120),
        child: Container(
          width: width,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          decoration: BoxDecoration(
            color: gmChanCard,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 3),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: logoUrl != null
                            ? SizedBox(
                                // Hubbens duk är 3:1 med 2 % marginal: loggan blir högst 35 % av kortet
                                height: width * 0.62 * 0.36,
                                child: BoundedNetworkImage(
                                    imageUrl: logoUrl!, fit: BoxFit.contain, maxWidth: 240),
                              )
                            : Text(channel.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Text(channel.number,
                          style: const TextStyle(color: Colors.white70, fontSize: 8)),
                    ),
                  ],
                ),
              ),
              Text(
                n != null ? '${_hhmm(n.start)} ${gmStripLive(n.name)}' : (loaded ? GmHub.emptyText(ppv: channel.isPpv) : ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 10),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: n?.progressAt(time) ?? 0,
                        minHeight: 2.5,
                        // PPV utan sändning: ingen rad, men höjden finns kvar så korten ligger i linje
                        backgroundColor: n == null && channel.isPpv ? Colors.transparent : Colors.white24,
                        color: _accent,
                      ),
                    ),
                  ),
                  if (n != null) const SizedBox(width: 6),
                  // Tom text utan program: raden behåller sin höjd, så korten ligger i linje
                  Text(n == null ? '' : _left(n, time),
                      style: const TextStyle(color: Color(0xFFD8E8F4), fontSize: 8.5)),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                x == null ? '' : '${_hhmm(x.start)} ${gmStripLive(x.name)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFC6D8E6), fontSize: 9.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgramCard extends StatelessWidget {
  final _Channel channel;
  final _Program? program;
  final double width;
  final String? imageUrl;

  /// Guidens bildadress, som avgör om bilden är en allmän arkivbild.
  final String? guide;
  final String? logoUrl;
  final bool showChannelBadge;
  final bool autofocus;
  final DateTime now;
  final VoidCallback onFocus;
  final VoidCallback onPressed;

  const _ProgramCard({
    required this.channel,
    required this.program,
    required this.width,
    required this.imageUrl,
    this.guide,
    required this.now,
    required this.onFocus,
    required this.onPressed,
    this.logoUrl,
    this.showChannelBadge = false,
    this.autofocus = false,
  });

  Widget _logo({double height = 34}) => logoUrl != null
      ? SizedBox(
          height: height,
          child: BoundedNetworkImage(imageUrl: logoUrl!, fit: BoxFit.contain, maxWidth: 240),
        )
      : Text(channel.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800));

  @override
  Widget build(BuildContext context) {
    final p = program;
    return _Focusable(
      autofocus: autofocus,
      onFocus: onFocus,
      onPressed: onPressed,
      builder: (focused) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: width * 9 / 16,
              decoration: BoxDecoration(
                color: _card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 4),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GmProgramPicture(guide: guide, url: imageUrl, logo: logoUrl, name: channel.name),
                    if (showChannelBadge && imageUrl != null)
                      Positioned(
                        right: 8,
                        bottom: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xCC06101A),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: _logo(height: 26),
                        ),
                      ),
                    if (showChannelBadge)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: _Tag(text: channel.number, color: const Color(0xCC06101A)),
                      ),
                    if (p != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: p.progressAt(now),
                          minHeight: 3,
                          backgroundColor: Colors.white24,
                          color: _accent,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 24,
              child: focused
                  ? _AutoScroll(
                      axis: Axis.horizontal,
                      child: Text(p == null ? channel.name : gmStripLive(p.name),
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(color: _accent, fontSize: 18, fontWeight: FontWeight.w600)),
                    )
                  : Text(p == null ? channel.name : gmStripLive(p.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _accent, fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    p == null
                        ? GmHub.emptyText(ppv: channel.isPpv)
                        : '${_hhmm(p.start)}–${_hhmm(p.end)} · ${_left(p, now, long: true)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ),
                if (logoUrl != null && !showChannelBadge)
                  SizedBox(
                    height: 20,
                    width: 60,
                    child: BoundedNetworkImage(imageUrl: logoUrl!, fit: BoxFit.contain, maxWidth: 120),
                  )
                else
                  Text(channel.name,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
              ],
            ),
          ],
        ),
      ),
    );
  }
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

/// Horisontell rad där exakt [perView] kort får plats och scrollen alltid
/// hamnar på en kortkant, så inget kort syns avklippt i början eller slutet.
class _SnapRow extends StatefulWidget {
  final double Function(double cardWidth) height;
  final double perView;
  final double gap;

  /// Ett unikt id per kort: markeringen följer med när raden läses om.
  final List<String> ids;
  final Widget Function(int index, double width, VoidCallback onFocused) itemBuilder;

  const _SnapRow({
    super.key,
    required this.height,
    required this.perView,
    required this.gap,
    required this.ids,
    required this.itemBuilder,
  });

  @override
  State<_SnapRow> createState() => _SnapRowState();
}

class _SnapRowState extends State<_SnapRow> {
  static const _edge = 8.0; // plats för fokus-förstoringen
  final _ctrl = ScrollController();
  int _first = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _focus(int i, double step) {
    var first = _first;
    if (i < first) first = i;
    final full = widget.perView.floor();
    if (i > first + full - 1) first = i - full + 1;
    _first = first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_ctrl.hasClients) return;
      final target = (first * step).clamp(0.0, _ctrl.position.maxScrollExtent);
      _ctrl.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = widget.perView;
      // Hela kort + ett halvt som sticker ut i högerkanten och visar att det finns fler.
      final w = (box.maxWidth - _edge - n.floor() * widget.gap) / n;
      final step = w + widget.gap;
      return SizedBox(
        height: widget.height(w),
        child: GmStableList(
          controller: _ctrl,
          axis: Axis.horizontal,
          padding: EdgeInsets.only(left: _edge, right: (48 - widget.gap).clamp(0.0, 48.0)),
          extent: step,
          ids: widget.ids,
          onShift: (n) => _first = (_first + n).clamp(0, widget.ids.length),
          itemBuilder: (_, i) => Padding(
            padding: EdgeInsets.only(right: widget.gap),
            child: widget.itemBuilder(i, w, () => _focus(i, step)),
          ),
        ),
      );
    },
  );
}

/// Rullar innehåll som inte får plats: väntar, glider till slutet, väntar, hoppar tillbaka.
class _AutoScroll extends StatefulWidget {
  final Widget child;
  final Axis axis;
  const _AutoScroll({super.key, required this.child, this.axis = Axis.vertical});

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
      // ca 30 px/s, minst 2 s
      final ms = (max / 30 * 1000).clamp(2000, 30000).toInt();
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
    scrollDirection: widget.axis,
    physics: const NeverScrollableScrollPhysics(),
    child: widget.child,
  );
}

/// "12 min", "1 tim 5 min", "<1 min". long lägger till "kvar".
String _left(_Program p, DateTime now, {bool long = false}) {
  final secs = p.end.difference(now).inSeconds;
  final m = (secs / 60).ceil();
  final txt = secs <= 60
      ? '<1 min'
      : m >= 60
          ? '${m ~/ 60} tim${m % 60 > 0 ? ' ${m % 60} min' : ''}'
          : '$m min';
  return long ? '$txt kvar' : txt;
}


/// Smal skärm (mobil): färre kort per rad och mindre marginaler.
bool _narrow(BuildContext context) => MediaQuery.sizeOf(context).width < 900;
double _pad(BuildContext context) => _narrow(context) ? 16 : 48;
