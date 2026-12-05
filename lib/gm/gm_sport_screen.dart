// Goldenmonkey: Sport- och PPV-sidan.
//
// En match = en rad, med en knapp per kanal som sänder den (PPV inräknat).
// Data kommer från hubbens sports.json, uppspelning sker via Jellyfin-kanalen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../ui/navigation/destinations.dart';
import 'gm_hub.dart';

const _bg = Color(0xFF06101A);
const _card = Color(0xFF0E1C2B);
const _cardPast = Color(0xFF0B1622);
const _chipBorder = Color(0xFF285A7D);
const _muted = Color(0xFFB9C9D6);
const _accent = Color(0xFF4FD1C5);
const _live = Color(0xFFD93A4A);

class GmSportScreen extends StatefulWidget {
  /// Bara evenemang som har en PPV-kanal.
  final bool ppvOnly;

  const GmSportScreen({super.key, this.ppvOnly = false});

  @override
  State<GmSportScreen> createState() => _GmSportScreenState();
}

class _GmSportScreenState extends State<GmSportScreen> {
  GmSports? _data;
  Object? _error;
  String _sport = 'Alla';
  bool _showPast = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // Hubben bygger om listan var 30:e minut; live-läge och förlopp räknas om varje minut.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    try {
      final d = await GmHub.instance.sports(force: force);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<GmSportEvent> get _events {
    final d = _data;
    if (d == null) return const [];
    return d.events.where((e) {
      if (widget.ppvOnly && !e.ppv) return false;
      if (_sport != 'Alla' && e.sport != _sport) return false;
      if (!_showPast && e.stateNow == GmEventState.past) return false;
      return true;
    }).toList();
  }

  List<String> get _sports {
    final d = _data;
    if (d == null) return const ['Alla'];
    final present = <String>{
      for (final e in d.events)
        if (!widget.ppvOnly || e.ppv) e.sport,
    };
    return ['Alla', ...d.sports.where(present.contains)];
  }

  Future<void> _play(GmChannelRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final id = await GmHub.instance.jellyfinChannelId(ref);
      if (!mounted) return;
      if (id == null) {
        final hub = GmHub.instance;
        final like = hub.similarNames(ref);
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(
              'Hittar inte "${ref.tune}" (${GmHub.norm(ref.tune)}) bland '
              '${hub.lastChannelCount ?? 0} Live TV-kanaler.'
              '${like.isEmpty ? '' : ' Liknande: ${like.join(', ')}'}',
            ),
          ),
        );
        GmHub.instance.clearChannelCache();
        return;
      }
      context.push(Destinations.liveTvChannel(id));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Kunde inte öppna kanalen: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.ppvOnly ? 'PPV' : 'Sport';
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: _data == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : _ErrorView(error: _error!, onRetry: () => _load(force: true)),
              )
            : _buildContent(title),
      ),
    );
  }

  Widget _buildContent(String title) {
    final events = _events;
    final featured = events
        .where((e) => e.stateNow != GmEventState.past)
        .take(3)
        .toList();
    return CustomScrollView(
      slivers: [
        // Kategorierna i en menyrad överst, samma stil som Live-startsidan (Sappa/Apple TV).
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(48, 10, 48, 0),
            child: Container(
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
                  for (final s in _sports) ...[
                    _Pill(
                      label: s,
                      selected: s == _sport,
                      onPressed: () => setState(() => _sport = s),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Container(
                    width: 1,
                    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    color: const Color(0x55FFFFFF),
                  ),
                  _Pill(
                    label: 'Visa tidigare',
                    selected: _showPast,
                    onPressed: () => setState(() => _showPast = !_showPast),
                  ),
                  const SizedBox(width: 4),
                  _Pill(
                    label: 'Uppdatera',
                    selected: false,
                    onPressed: () => _load(force: true),
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(48, 14, 48, 4),
          sliver: SliverToBoxAdapter(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: _accent,
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 20),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    widget.ppvOnly
                        ? 'Evenemang som pågår eller startar inom 48 h'
                        : 'Sport på TV och PPV, en rad per match',
                    style: const TextStyle(color: _muted, fontSize: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (featured.isNotEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 200,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 8),
                scrollDirection: Axis.horizontal,
                itemCount: featured.length,
                separatorBuilder: (_, _) => const SizedBox(width: 20),
                itemBuilder: (_, i) => _FeaturedCard(
                  event: featured[i],
                  autofocus: i == 0,
                  onPressed: () => _play(featured[i].channels.first),
                ),
              ),
            ),
          ),
        if (events.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(48),
              child: Text(
                'Inga sändningar just nu.',
                style: TextStyle(color: _muted, fontSize: 22),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(48, 0, 48, 48),
            sliver: SliverList.separated(
              itemCount: events.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _EventRow(
                event: events[i],
                autofocus: featured.isEmpty && i == 0,
                onPlay: _play,
              ),
            ),
          ),
      ],
    );
  }
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _dayLabel(DateTime t) {
  final now = DateTime.now();
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = d.difference(today).inDays;
  if (diff == 0) return 'Idag';
  if (diff == 1) return 'Imorgon';
  if (diff == -1) return 'Igår';
  return '${t.day}/${t.month}';
}

class _FocusableBox extends StatefulWidget {
  final Widget Function(bool focused) builder;
  final VoidCallback onPressed;
  final bool autofocus;
  final BorderRadius radius;

  const _FocusableBox({
    required this.builder,
    required this.onPressed,
    this.autofocus = false,
    this.radius = const BorderRadius.all(Radius.circular(12)),
  });

  @override
  State<_FocusableBox> createState() => _FocusableBoxState();
}

class _FocusableBoxState extends State<_FocusableBox> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      autofocus: widget.autofocus,
      borderRadius: widget.radius,
      onTap: widget.onPressed,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.4,
            duration: const Duration(milliseconds: 150),
          );
        }
      },
      child: widget.builder(_focused),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const _Pill({required this.label, required this.selected, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return _FocusableBox(
      radius: BorderRadius.circular(22),
      onPressed: onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFE9F1F7) : Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: focused ? Colors.white : Colors.transparent,
            width: 2.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF0A1420) : Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _FeaturedCard extends StatelessWidget {
  final GmSportEvent event;
  final bool autofocus;
  final VoidCallback onPressed;

  const _FeaturedCard({required this.event, required this.autofocus, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final live = event.stateNow == GmEventState.live;
    return _FocusableBox(
      autofocus: autofocus,
      radius: BorderRadius.circular(16),
      onPressed: onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 520,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 4),
          color: _card,
          image: event.image.isNotEmpty
              ? DecorationImage(
                  image: NetworkImage(event.image),
                  fit: BoxFit.cover,
                  colorFilter: ColorFilter.mode(
                    Colors.black.withValues(alpha: 0.45),
                    BlendMode.darken,
                  ),
                )
              : null,
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (live) const _Badge(text: '● LIVE', color: _live),
                if (live) const SizedBox(width: 8),
                _Badge(text: event.sport.toUpperCase(), color: const Color(0xCC06101A)),
                const Spacer(),
                Text(
                  '${_dayLabel(event.start)} ${_hhmm(event.start)}',
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const Spacer(),
            if (event.league.isNotEmpty)
              Text(
                event.league,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFCFE0EC), fontSize: 16, fontWeight: FontWeight.w600),
              ),
            Text(
              event.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800),
            ),
            if (live) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: event.progress,
                  minHeight: 6,
                  backgroundColor: Colors.white24,
                  color: _accent,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;

  const _Badge({required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
    ),
  );
}

class _EventRow extends StatelessWidget {
  final GmSportEvent event;
  final bool autofocus;
  final Future<void> Function(GmChannelRef) onPlay;

  const _EventRow({required this.event, required this.autofocus, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final state = event.stateNow;
    final past = state == GmEventState.past;
    return Opacity(
      opacity: past ? 0.6 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        decoration: BoxDecoration(
          color: past ? _cardPast : _card,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _hhmm(event.start),
                    style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700),
                  ),
                  Text(_dayLabel(event.start), style: const TextStyle(color: _muted, fontSize: 14)),
                ],
              ),
            ),
            Container(
              width: 130,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF183A55),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                event.sport,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _accent, fontSize: 24, fontWeight: FontWeight.w700),
                  ),
                  if (event.league.isNotEmpty)
                    Text(
                      event.league,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 16),
                    ),
                ],
              ),
            ),
            if (state == GmEventState.live) ...[
              const _Badge(text: '● LIVE', color: _live),
              const SizedBox(width: 14),
            ],
            Flexible(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < event.channels.length; i++)
                    _ChannelChip(
                      ref: event.channels[i],
                      autofocus: autofocus && i == 0,
                      onPressed: () => onPlay(event.channels[i]),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelChip extends StatelessWidget {
  final GmChannelRef ref;
  final bool autofocus;
  final VoidCallback onPressed;

  const _ChannelChip({required this.ref, required this.autofocus, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final start = ref.start;
    return _FocusableBox(
      autofocus: autofocus,
      radius: BorderRadius.circular(10),
      onPressed: onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: focused ? Colors.white : _card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ref.ppv ? _accent : _chipBorder, width: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (start != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: _chipBorder, width: 2)),
                ),
                child: Text(
                  _hhmm(start),
                  style: TextStyle(
                    color: focused ? _bg : Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                ref.name,
                style: TextStyle(
                  color: focused ? _bg : Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;

  const _ErrorView({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Kunde inte hämta sportdata från hubben (${GmHub.baseUrl}).',
          style: const TextStyle(color: Colors.white, fontSize: 22),
        ),
        const SizedBox(height: 8),
        Text('$error', style: const TextStyle(color: _muted, fontSize: 16)),
        const SizedBox(height: 20),
        _Pill(label: 'Försök igen', selected: true, onPressed: onRetry),
      ],
    );
  }
}
