// Goldenmonkey: Sport- och PPV-sidan i samma stil som Live-start.
//
//   Menyrad överst:  sporterna (filtrerar hela sidan)
//   Hero:            markerat event med bild, liga, kanal, tid/nedräkning
//   Rader:           Pågår nu · Startar snart · Senare i dag · I morgon · [dag] · Tidigare i dag
//
// Data kommer från hubbens sports.json, uppspelning sker via Jellyfin-kanalen.
// Sidan hämtar om listan var femte minut.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../ui/navigation/destinations.dart';
import '../ui/widgets/bounded_network_image.dart';
import 'gm_catchup_screen.dart';
import 'gm_hub.dart';
import 'gm_region.dart';
import 'gm_region_player.dart';
import 'gm_ui.dart';
import 'gm_stable_list.dart';

const _weekdays = ['måndag', 'tisdag', 'onsdag', 'torsdag', 'fredag', 'lördag', 'söndag'];

class GmSportScreen extends StatefulWidget {
  /// Bara evenemang som har en PPV-kanal.
  final bool ppvOnly;

  const GmSportScreen({super.key, this.ppvOnly = false});

  @override
  State<GmSportScreen> createState() => _GmSportScreenState();
}

/// Eventet har pågått en stund och alla dess kanaler är testade efter start och
/// fungerar inte. PPV-kanaler visar ofta en svart platshållare tills eventet
/// börjar, så kommande event och tester från före start räknas inte.
bool _broken(GmSportEvent e) {
  final now = DateTime.now();
  if (e.channels.isEmpty || e.stateNow != GmEventState.live) return false;
  if (now.difference(e.start) < const Duration(minutes: 5)) return false;
  final after = e.start.add(const Duration(minutes: 2));
  return e.channels.every((c) {
    final h = GmHub.instance.health[c.token];
    return h != null && !h.ok && h.checked.isAfter(after);
  });
}

/// Fungerande först, otestade sedan, trasiga sist.
List<GmChannelRef> _ordered(GmSportEvent e) {
  int rank(GmChannelRef c) => switch (c.healthy) {
    true => 0,
    null => 1,
    false => 2,
  };
  return [...e.channels]..sort((a, b) => rank(a).compareTo(rank(b)));
}

class _Section {
  final String title;
  final List<GmSportEvent> events;
  const _Section(this.title, this.events);
}

class _GmSportScreenState extends State<GmSportScreen> {
  GmSports? _data;
  Object? _error;
  String _sport = 'Alla';
  GmSportEvent? _focused;
  Timer? _tick;
  Timer? _reload;

  @override
  void initState() {
    super.initState();
    GmRegion.changed.addListener(_regionChanged);
    _load();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _reload = Timer.periodic(const Duration(minutes: 5), (_) => _load(force: true));
  }

  @override
  void dispose() {
    GmRegion.changed.removeListener(_regionChanged);
    _tick?.cancel();
    _reload?.cancel();
    super.dispose();
  }

  void _regionChanged() => _load(force: true);

  Future<void> _load({bool force = false}) async {
    try {
      final d = await GmHub.instance.sports(force: force);
      if (GmHub.enabled) unawaited(GmHub.instance.groupsByName()); // laddar catch-up-info
      if (mounted) {
        setState(() {
          _data = d;
          if (!_sports.contains(_sport)) _sport = 'Alla';
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  static List<String> _ids(List<GmSportEvent> events) {
    final seen = <String, int>{};
    return [
      for (final e in events)
        if ('${e.title} ${e.start.millisecondsSinceEpoch}' case final id)
          '$id ${seen[id] = (seen[id] ?? 0) + 1}',
    ];
  }

  List<GmSportEvent> get _events {
    final d = _data;
    if (d == null) return const [];
    final league = _leagues.where((l) => l.name == _sport).firstOrNull;
    return d.events.where((e) {
      if (widget.ppvOnly && !e.ppv) return false;
      if (league != null) return league.has(e);
      if (_sport != 'Alla' && e.sport != _sport) return false;
      return true;
    }).toList();
  }

  /// Spanska ligor som egna val (inte på PPV-sidan).
  List<GmLeague> get _leagues => widget.ppvOnly ? const [] : GmRegion.leagues;

  List<String> get _sports {
    final d = _data;
    if (d == null) return const ['Alla'];
    final present = <String>{
      for (final e in d.events)
        if (!widget.ppvOnly || e.ppv) e.sport,
    };
    return ['Alla', for (final l in _leagues) l.name, ...d.sports.where(present.contains)];
  }

  List<_Section> _sections(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final soon = now.add(const Duration(hours: 3));
    final live = <GmSportEvent>[];
    final starting = <GmSportEvent>[];
    final laterToday = <GmSportEvent>[];
    final byDay = <DateTime, List<GmSportEvent>>{};
    final past = <GmSportEvent>[];
    final filler = <GmSportEvent>[];
    final broken = <GmSportEvent>[];
    for (final e in _events) {
      if (e.filler) {
        if (e.stateNow == GmEventState.live) filler.add(e);
        continue;
      }
      if (_broken(e) && e.stateNow != GmEventState.past) {
        broken.add(e);
        continue;
      }
      switch (e.stateNow) {
        case GmEventState.live:
          live.add(e);
        case GmEventState.past:
          if (!e.stop.isBefore(today)) past.add(e);
        case GmEventState.upcoming:
          final day = DateTime(e.start.year, e.start.month, e.start.day);
          if (e.start.isBefore(soon)) {
            starting.add(e);
          } else if (day == today) {
            laterToday.add(e);
          } else {
            (byDay[day] ??= []).add(e);
          }
      }
    }
    int byStart(GmSportEvent a, GmSportEvent b) => a.start.compareTo(b.start);
    live.sort(byStart);
    starting.sort(byStart);
    laterToday.sort(byStart);
    past.sort((a, b) => b.start.compareTo(a.start));
    final days = byDay.keys.toList()..sort();
    return [
      if (live.isNotEmpty) _Section('Pågår nu', live),
      if (starting.isNotEmpty) _Section('Startar snart', starting),
      if (laterToday.isNotEmpty) _Section('Senare i dag', laterToday),
      for (final d in days)
        _Section(
          d.difference(today).inDays == 1 ? 'I morgon' : '${_weekdays[d.weekday - 1][0].toUpperCase()}${_weekdays[d.weekday - 1].substring(1)} ${d.day}/${d.month}',
          byDay[d]!..sort(byStart),
        ),
      if (past.isNotEmpty) _Section('Tidigare i dag', past),
      if (filler.isNotEmpty) _Section('Sportkanaler', filler..sort(byStart)),
      if (broken.isNotEmpty) _Section('Fungerar inte just nu', broken..sort(byStart)),
    ];
  }

  Future<void> _playRef(GmChannelRef ref) async {
    if (ref.country != 'SE') {
      return GmRegionPlayer.open(context, region: ref.country, token: ref.token, name: ref.name);
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      final id = await GmHub.instance.jellyfinChannelId(ref);
      if (!mounted) return;
      if (id == null) {
        GmHub.instance.clearChannelCache();
        messenger.showSnackBar(SnackBar(content: Text('Hittar inte kanalen ${ref.name} i Live TV.')));
        return;
      }
      context.push(Destinations.liveTvChannel(id));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Kunde inte öppna kanalen: $e')));
    }
  }

  /// Catch-up-adress för ett avslutat event, via första kanal som har arkiv.
  (String, GmChannelRef)? _catchup(GmSportEvent e) {
    for (final c in e.channels) {
      final url = GmHub.instance.catchupUrl(c.name, e.start, e.stop) ??
          GmHub.instance.catchupUrl(c.tune, e.start, e.stop);
      if (url != null) return (url, c);
    }
    return null;
  }

  Future<void> _open(GmSportEvent e) async {
    switch (e.stateNow) {
      case GmEventState.live:
        final chans = _ordered(e);
        if (chans.length == 1 && chans.first.healthy != false) return _playRef(chans.first);
        final pick = await _pickChannel(e);
        if (pick != null) await _playRef(pick);
      case GmEventState.past:
        final cu = _catchup(e);
        if (cu != null) {
          await GmCatchupScreen.open(context,
              url: cu.$1, title: e.title, channelName: cu.$2.name, start: e.start, end: e.stop);
        } else {
          await _info(e, 'Eventet är slut och finns inte i arkivet.');
        }
      case GmEventState.upcoming:
        await _info(e, 'Startar ${_when(e.start)} kl. ${gmHhmm(e.start)}.');
    }
  }

  Widget _statusIcon(GmChannelRef c) => switch (c.healthy) {
    true => const Icon(Icons.check_circle, color: gmAccent, size: 20),
    false => const Icon(Icons.cancel, color: Color(0xFFD93A4A), size: 20),
    null => const Icon(Icons.radio_button_unchecked, color: gmMuted, size: 18),
  };

  String _statusText(GmChannelRef c) {
    final h = GmHub.instance.health[c.token];
    final parts = [
      if (c.ppv) 'PPV',
      if (h != null) (h.ok ? 'fungerar' : 'fungerar inte: ${h.why}') + ' (${gmHhmm(h.checked)})' else 'inte testad',
    ];
    return parts.join(' · ');
  }

  Future<GmChannelRef?> _pickChannel(GmSportEvent e, {bool report = false}) async {
    final chans = _ordered(e);
    final picked = await showDialog<Object>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0E1C2B),
        child: SizedBox(
          width: 520,
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                child: Text(report ? 'Vilken kanal fungerar inte?' : 'Välj kanal för ${e.title}',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              for (var i = 0; i < chans.length; i++)
                ListTile(
                  autofocus: i == 0,
                  leading: chans[i].logo.isEmpty
                      ? _statusIcon(chans[i])
                      : SizedBox(
                          width: 48,
                          height: 30,
                          child: BoundedNetworkImage(imageUrl: chans[i].logo, fit: BoxFit.contain, maxWidth: 120),
                        ),
                  title: Text('${chans[i].name}${GmRegion.badge(e) == null ? '' : ' · ${chans[i].country}'}', style: const TextStyle(color: Colors.white, fontSize: 16)),
                  subtitle: Text(_statusText(chans[i]), style: const TextStyle(color: gmMuted, fontSize: 12)),
                  trailing: chans[i].logo.isEmpty ? null : _statusIcon(chans[i]),
                  onTap: () => Navigator.of(ctx).pop(chans[i]),
                ),
              if (!report) ...[
                const Divider(color: Color(0x33FFFFFF)),
                ListTile(
                  leading: const Icon(Icons.report_outlined, color: gmMuted),
                  title: const Text('Rapportera att en kanal inte fungerar',
                      style: TextStyle(color: gmMuted, fontSize: 15)),
                  onTap: () => Navigator.of(ctx).pop('report'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (picked == 'report') {
      final bad = await _pickChannel(e, report: true);
      if (bad != null && mounted) {
        final ok = await GmHub.instance.reportBroken(bad.token);
        if (!mounted) return null;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok
              ? '${bad.name} är markerad som trasig tills hubben testat den igen.'
              : 'Kunde inte rapportera ${bad.name}.'),
        ));
        setState(() {});
      }
      return null;
    }
    return picked is GmChannelRef ? picked : null;
  }

  Future<void> _info(GmSportEvent e, String message) => showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: const Color(0xFF0E1C2B),
      child: SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(e.title,
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                [if (e.league.isNotEmpty) e.league, e.sport].join(' · '),
                style: const TextStyle(color: gmMuted, fontSize: 15),
              ),
              const SizedBox(height: 10),
              Text(message, style: const TextStyle(color: Colors.white, fontSize: 16)),
              const SizedBox(height: 6),
              Text('Sänds på: ${e.channels.map((c) => c.name).join(', ')}',
                  style: const TextStyle(color: gmMuted, fontSize: 14)),
              if (e.desc.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(e.desc,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFFDCE6EE), fontSize: 14, height: 1.3)),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Stäng'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  String _when(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    return switch (d) {
      0 => 'i dag',
      1 => 'i morgon',
      _ => '${_weekdays[t.weekday - 1]} ${t.day}/${t.month}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final onTop = gmOnTop(context);
    if (_data == null) {
      return Scaffold(
        backgroundColor: gmBg,
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Kunde inte hämta sport från hubben:\n$_error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 18)),
                    const SizedBox(height: 16),
                    GmPill(label: 'Försök igen', selected: true, onPressed: () => _load(force: true)),
                  ],
                ),
        ),
      );
    }
    final now = DateTime.now();
    final sections = _sections(now);
    final all = [for (final s in sections) ...s.events];
    final focused = (_focused != null && all.contains(_focused)) ? _focused : (all.isEmpty ? null : all.first);
    final heroImage = focused?.image ?? '';

    return Scaffold(
      backgroundColor: gmBg,
      body: Stack(
        children: [
          if (heroImage.isNotEmpty)
            Positioned(
              top: 0,
              right: 0,
              width: MediaQuery.sizeOf(context).width * 0.62,
              height: MediaQuery.sizeOf(context).height * 0.62,
              child: BoundedNetworkImage(imageUrl: heroImage, fit: BoxFit.cover, maxWidth: 1280),
            ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [gmBg, Color(0xCC06101A), Color(0x0006101A)],
                  stops: [0.25, 0.5, 0.8],
                ),
              ),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [gmBg, gmBg, Color(0x0006101A)],
                  stops: [0.0, 0.4, 0.65],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(_pad(context), 10, _pad(context), 0),
                  child: GmMenuBar(
                    center: false,
                    children: [
                      for (final s in _sports)
                        GmPill(
                          label: s,
                          selected: s == _sport,
                          onPressed: () => setState(() {
                            _sport = s;
                            _focused = null;
                          }),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(_pad(context), 12, _pad(context), 0),
                  child: SizedBox(
                    height: 170,
                    child: focused == null
                        ? Align(
                            alignment: Alignment.bottomLeft,
                            child: Text(
                              widget.ppvOnly
                                  ? 'Inga PPV-event just nu.'
                                  : _sport == 'Alla'
                                      ? 'Ingen sport just nu.'
                                      : 'Inga sändningar i $_sport de närmaste dagarna.',
                              style: const TextStyle(color: gmMuted, fontSize: 22),
                            ),
                          )
                        : _Hero(event: focused, now: now, ppvTitle: widget.ppvOnly),
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(_pad(context), 0, 0, 32),
                    children: [
                      for (var si = 0; si < sections.length; si++) ...[
                        const SizedBox(height: 14),
                        Text(sections[si].title,
                            style: const TextStyle(color: gmMuted, fontSize: 22, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 8),
                        GmSnapRow(
                          key: ValueKey('rad-${sections[si].title}'),
                          height: (w) => w * 9 / 16 + 62,
                          perView: _narrow(context) ? 1.5 : 4.5,
                          gap: 16,
                          ids: _ids(sections[si].events),
                          itemBuilder: (i, width, onFocused) {
                            final e = sections[si].events[i];
                            return _EventCard(
                              event: e,
                              width: width,
                              now: now,
                              autofocus: si == 0 && i == 0 && onTop,
                              catchup: e.stateNow == GmEventState.past && _catchup(e) != null,
                              onFocus: () {
                                onFocused();
                                if (!identical(_focused, e)) setState(() => _focused = e);
                              },
                              onPressed: () => _open(e),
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
  final GmSportEvent event;
  final DateTime now;
  final bool ppvTitle;
  const _Hero({required this.event, required this.now, required this.ppvTitle});

  @override
  Widget build(BuildContext context) {
    final e = event;
    final state = e.stateNow;
    final channel = e.channels.isEmpty ? '' : e.channels.first.name;
    final tags = <String>[e.sport, if (e.league.isNotEmpty && e.league != e.sport) e.league, if (e.ppv) 'PPV'];
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(e.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: gmAccent, fontSize: 36, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Row(
            children: [
              Flexible(
                child: Text(
                  '${channel.isEmpty ? '' : '$channel   '}${gmHhmm(e.start)}–${gmHhmm(e.stop)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 12),
              if (state == GmEventState.live) ...[
                SizedBox(
                  width: 180,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: e.progress,
                      minHeight: 4,
                      backgroundColor: Colors.white24,
                      color: gmAccent,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text('${gmSpan(e.stop.difference(now))} kvar',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
              ] else if (state == GmEventState.upcoming)
                Text('Startar om ${gmSpan(e.start.difference(now))}',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600))
              else
                const Text('Avslutat', style: TextStyle(color: gmMuted, fontSize: 16)),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [for (final t in tags) GmTag(t)]),
          if (e.desc.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 17 * 1.3 * 2 + 2,
              child: GmAutoScroll(
                key: ValueKey('${e.title}${e.start}'),
                child: Text(e.desc,
                    style: const TextStyle(color: Color(0xFFDCE6EE), fontSize: 17, height: 1.3)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  final GmSportEvent event;
  final double width;
  final DateTime now;
  final bool autofocus;
  final bool catchup;
  final VoidCallback onFocus;
  final VoidCallback onPressed;

  const _EventCard({
    required this.event,
    required this.width,
    required this.now,
    required this.autofocus,
    required this.catchup,
    required this.onFocus,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final e = event;
    final state = e.stateNow;
    final logo = e.channels.isEmpty ? '' : e.channels.first.logo;
    final broken = _broken(e) && state != GmEventState.past;
    final meta = broken ? 'Fungerar inte just nu' : switch (state) {
      GmEventState.live => '${gmHhmm(e.start)}–${gmHhmm(e.stop)} · ${gmSpan(e.stop.difference(now))} kvar',
      GmEventState.upcoming => e.start.difference(now) < const Duration(hours: 3)
          ? '${gmHhmm(e.start)} · om ${gmSpan(e.start.difference(now))}'
          : '${gmHhmm(e.start)}–${gmHhmm(e.stop)}',
      GmEventState.past => '${gmHhmm(e.start)}–${gmHhmm(e.stop)}${catchup ? ' · ↻' : ''}',
    };
    return GmFocusable(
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
                color: gmChanCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 4),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Opacity(
                  opacity: (state == GmEventState.past && !catchup) || broken ? 0.45 : 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (e.image.isNotEmpty)
                        BoundedNetworkImage(imageUrl: e.image, fit: BoxFit.cover, maxWidth: 640)
                      else if (logo.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.all(width * 0.14),
                          child: BoundedNetworkImage(imageUrl: logo, fit: BoxFit.contain, maxWidth: 320),
                        )
                      else
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(e.sport,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      if (GmRegion.badge(e) case final String land)
                        Positioned(top: 8, right: 8, child: GmTag(land, color: const Color(0xCC06101A))),
                      if (state == GmEventState.live)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: e.progress,
                            minHeight: 3,
                            backgroundColor: Colors.white24,
                            color: gmAccent,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(e.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: gmAccent, fontSize: 18, fontWeight: FontWeight.w600)),
            Row(
              children: [
                Expanded(
                  child: Text(meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: gmMuted, fontSize: 13)),
                ),
                if (logo.isNotEmpty && e.image.isNotEmpty)
                  SizedBox(
                    height: 18,
                    width: 44,
                    child: BoundedNetworkImage(imageUrl: logo, fit: BoxFit.contain, maxWidth: 120),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


/// Smal skärm (mobil): färre kort per rad och mindre marginaler.
bool _narrow(BuildContext context) => MediaQuery.sizeOf(context).width < 900;
double _pad(BuildContext context) => _narrow(context) ? 16 : 48;
