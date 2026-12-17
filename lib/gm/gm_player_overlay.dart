// Goldenmonkey: Sappa-lik styrning i live-spelaren (Android TV).
//
//   Kanalbyte / pil upp utan något öppet -> infobanner uppe till höger (5 s)
//   Pil ned                              -> kanalremsa längst ned
//   Pil upp i remsan                     -> den markerade kanalens tablå
//   Vänster/höger                        -> bläddra, OK -> byt kanal / spela
//   Bakåt / pil ned                      -> ett steg tillbaka
//
// Allt ritas här; spelaren skickar bara tangenterna hit och byter kanal när
// vi ber om det.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../data/viewmodels/live_tv_guide_view_model.dart';
import '../ui/widgets/bounded_network_image.dart';
import 'gm_stock.dart';
import 'gm_ui.dart';
import 'gm_hub.dart';
import 'gm_region.dart';

const _chanCard = Color(0xB31C6AA8);
const _accent = Color(0xFF4FD1C5);
const _panel = Color(0xE60B1724);
const _muted = Color(0xFFB9C9D6);
const _chip = Color(0xD9285A7D);
const _live = Color(0xFFD93A4A);

enum GmOverlayMode { none, banner, strip, epg }

class GmProg {
  final String id;
  final String name;
  final DateTime start;
  final DateTime end;
  final String? overview;
  final List<String> genres;
  final String? imageTag;
  final int? season;
  final int? episode;

  GmProg.fromJson(Map<String, dynamic> j)
    : id = j['Id']?.toString() ?? '',
      name = (j['Name'] as String? ?? '')
          .replaceFirst(RegExp(r'^\s*live\s*:\s*', caseSensitive: false), ''),
      start = DateTime.parse(j['StartDate'] as String).toLocal(),
      end = DateTime.parse(j['EndDate'] as String).toLocal(),
      overview = j['Overview'] as String?,
      genres = [for (final g in (j['Genres'] as List? ?? const [])) g.toString()],
      imageTag = (j['ImageTags'] as Map?)?['Primary'] as String?,
      season = (j['ParentIndexNumber'] as num?)?.toInt(),
      episode = (j['IndexNumber'] as num?)?.toInt();

  bool isOnAt(DateTime t) => !t.isBefore(start) && t.isBefore(end);
  bool isPastAt(DateTime t) => !end.isAfter(t);
  double progressAt(DateTime t) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (t.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _left(GmProg p, DateTime now) {
  final secs = p.end.difference(now).inSeconds;
  final m = (secs / 60).ceil();
  if (secs <= 60) return '<1 min';
  return m >= 60 ? '${m ~/ 60} tim${m % 60 > 0 ? ' ${m % 60} min' : ''}' : '$m min';
}

const _genreSv = {
  'sports': 'Sport', 'sport': 'Sport', 'soccer': 'Fotboll', 'football': 'Fotboll',
  'ice hockey': 'Ishockey', 'hockey': 'Ishockey', 'news': 'Nyheter', 'movie': 'Film',
  'movies': 'Film', 'series': 'Serie', 'documentary': 'Dokumentär',
  'entertainment': 'Underhållning', 'kids': 'Barn', 'children': 'Barn', 'music': 'Musik',
  'comedy': 'Komedi', 'reality': 'Reality', 'talk': 'Talkshow', 'lifestyle': 'Livsstil',
};
String _svGenre(String g) => _genreSv[g.trim().toLowerCase()] ?? g;

class GmPlayerController extends ChangeNotifier {
  final List<GuideChannel> channels;
  final Future<void> Function(int index) onTune;
  final void Function(String message) onMessage;

  /// Spela ett sänt program (url från hubbens /catchup/).
  /// [live] = "Börja om" på programmet som pågår.
  final Future<void> Function(String url, GmProg program, GuideChannel channel, bool live) onCatchup;

  /// Pekskärm (mobil): tryck och svep i stället för fjärrkontrollens pilar.
  final bool touch;

  GmPlayerController({
    required this.channels,
    required this.onTune,
    required this.onMessage,
    required this.onCatchup,
    this.touch = false,
  }) {
    // Grupperna behövs för att känna igen radiokanaler
    unawaited(GmHub.instance.groupsByName().then((_) => notifyListeners()));
  }

  bool isRadio(GuideChannel c) => GmHub.instance.groupOf(c.name) == 'Radio';

  final _client = GetIt.instance<MediaServerClient>();
  final Map<String, List<GmProg>> _programs = {};
  final Set<String> _loading = {};
  Timer? _bannerTimer;
  Timer? _tick;

  GmOverlayMode mode = GmOverlayMode.none;
  int bannerIndex = 0;
  int stripIndex = 0;
  int stripFirst = 0;
  int epgIndex = 0;

  /// Kanalen som spelas just nu (för "Börja om").
  int playingIndex = 0;

  static const stripFull = 6; // hela kort i remsan; ett halvt till syns i kanten

  bool get isOpen => mode == GmOverlayMode.strip || mode == GmOverlayMode.epg;

  List<GmProg>? programsFor(String channelId) => _programs[channelId];

  /// Programmet som sänds, eller null när hubben säger att kanalen bara visar en platshållare.
  GmProg? nowOn(GuideChannel c, DateTime t) {
    if (GmHub.instance.isOffAir(c.name, t)) return null;
    for (final p in _programs[c.id] ?? const <GmProg>[]) {
      if (p.isOnAt(t)) return p;
    }
    return null;
  }

  /// Programmets titel på kanalen som är vald i remsan, "Ingen tablå" för hubbens platshållare.
  String titleOf(GmProg p, DateTime now) =>
      GmHub.isPlaceholder(GmHub.instance.offAirOf(channels[stripIndex].name), p.start, p.end, now)
          ? GmHub.emptyText(ppv: GmHub.instance.isPpv(channels[stripIndex].name))
          : p.name;

  /// Programbilden i tablån, eller kanalloggan när programmet bara har en allmän arkivbild.
  Widget picture(GmProg p, String url, int maxWidth) {
    final ch = channels[stripIndex];
    return GmProgramPicture(
        guide: GmRegion.imageOf(ch.name, p.name, p.start), url: url, logo: logoUrl(ch), name: ch.name, maxWidth: maxWidth);
  }

  GmProg? nextOn(String channelId, DateTime t) {
    for (final p in _programs[channelId] ?? const <GmProg>[]) {
      if (!p.start.isBefore(t)) return p;
    }
    return null;
  }

  /// Hubbens logga. Polyfins bara för kanaler som hubben saknar, eller när den inte svarar.
  String? logoUrl(GuideChannel c) => GmHub.instance.logoOf(c.name) ?? _polyfinLogo(c);

  String? _polyfinLogo(GuideChannel c) => c.imageTag == null
      ? null
      : _client.imageApi.getPrimaryImageUrl(c.id, maxHeight: 120, tag: c.imageTag);

  String? imageUrl(GmProg p, {int maxWidth = 640}) => p.imageTag == null
      ? null
      : _client.imageApi.getPrimaryImageUrl(p.id, maxWidth: maxWidth, tag: p.imageTag);

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  /// Hämtar tablå för kanalerna runt [index] (12 h bakåt, 12 h framåt).
  Future<void> _ensure(int index, {int radius = 8}) async {
    if (channels.isEmpty) return;
    final ids = <String>[];
    for (var i = index - radius; i <= index + radius; i++) {
      final c = channels[i % channels.length];
      if (!_programs.containsKey(c.id) && !_loading.contains(c.id)) ids.add(c.id);
    }
    if (ids.isEmpty) return;
    _loading.addAll(ids);
    final now = DateTime.now();
    try {
      final res = await _client.liveTvApi.getGuide(
        startDate: now.subtract(const Duration(hours: 12)),
        endDate: now.add(const Duration(hours: 12)),
        channelIds: ids,
        fields: 'Overview,Genres',
        enableTotalRecordCount: false,
        enableImages: true,
        enableUserData: false,
        userId: _client.userId,
      );
      for (final id in ids) {
        _programs[id] = [];
      }
      for (final raw in (res['Items'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(raw as Map);
        final p = GmProg.fromJson(m);
        (_programs[m['ChannelId']?.toString() ?? ''] ??= []).add(p);
      }
      for (final id in ids) {
        _programs[id]!.sort((a, b) => a.start.compareTo(b.start));
      }
    } catch (_) {
      // Kanalerna får försöka igen nästa gång de syns.
    } finally {
      _loading.removeAll(ids);
      notifyListeners();
    }
  }

  void _startTick() {
    _tick ??= Timer.periodic(const Duration(seconds: 30), (_) => notifyListeners());
  }

  void showBanner(int index) {
    _startTick();
    playingIndex = index;
    bannerIndex = index;
    if (!isOpen) mode = GmOverlayMode.banner;
    unawaited(_ensure(index, radius: 2));
    _bannerTimer?.cancel();
    _bannerTimer = Timer(const Duration(seconds: 5), () {
      if (mode == GmOverlayMode.banner) {
        mode = GmOverlayMode.none;
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void openStrip(int currentIndex) {
    _startTick();
    playingIndex = currentIndex;
    _bannerTimer?.cancel();
    mode = GmOverlayMode.strip;
    stripIndex = currentIndex;
    stripFirst = (currentIndex - 2).clamp(0, (channels.length - stripFull).clamp(0, 1 << 30));
    unawaited(_ensure(currentIndex));
    notifyListeners();
  }

  void _openEpg() {
    final c = channels[stripIndex];
    final list = _programs[c.id] ?? const <GmProg>[];
    final now = DateTime.now();
    final live = list.indexWhere((p) => p.isOnAt(now));
    epgIndex = live >= 0 ? live : 0;
    mode = GmOverlayMode.epg;
    notifyListeners();
  }

  /// Ett steg tillbaka. Sant om något stängdes.
  bool back() {
    switch (mode) {
      case GmOverlayMode.epg:
        mode = GmOverlayMode.strip;
      case GmOverlayMode.strip:
      case GmOverlayMode.banner:
        mode = GmOverlayMode.none;
      case GmOverlayMode.none:
        return false;
    }
    notifyListeners();
    return true;
  }

  void _moveStrip(int delta) {
    final n = channels.length;
    if (n == 0) return;
    stripIndex = (stripIndex + delta).clamp(0, n - 1);
    if (stripIndex < stripFirst) stripFirst = stripIndex;
    if (stripIndex > stripFirst + stripFull - 1) stripFirst = stripIndex - stripFull + 1;
    unawaited(_ensure(stripIndex));
    notifyListeners();
  }

  /// Tangenter från spelaren. Sant = vi tog hand om den.
  bool handleKey(KeyEvent event, int currentIndex) {
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    switch (mode) {
      case GmOverlayMode.none:
      case GmOverlayMode.banner:
        if (key == LogicalKeyboardKey.arrowDown) {
          if (down) openStrip(currentIndex);
          return true;
        }
        if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.info) {
          if (down) showBanner(currentIndex);
          return true;
        }
        return false;
      case GmOverlayMode.strip:
        if (key == LogicalKeyboardKey.arrowLeft) {
          _moveStrip(-1);
        } else if (key == LogicalKeyboardKey.arrowRight) {
          _moveStrip(1);
        } else if (key == LogicalKeyboardKey.arrowUp) {
          if (down) _openEpg();
        } else if (key == LogicalKeyboardKey.arrowDown) {
          if (down) back();
        } else if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
          if (down) {
            final target = stripIndex;
            mode = GmOverlayMode.none;
            notifyListeners();
            if (target != currentIndex) unawaited(onTune(target));
          }
        } else {
          return false;
        }
        return true;
      case GmOverlayMode.epg:
        return _handleEpgKey(key, down, currentIndex);
    }
  }

  bool _handleEpgKey(LogicalKeyboardKey key, bool down, int currentIndex) {
    {
        final c = channels[stripIndex];
        final list = _programs[c.id] ?? const <GmProg>[];
        if (key == LogicalKeyboardKey.arrowLeft) {
          if (epgIndex > 0) epgIndex--;
          notifyListeners();
        } else if (key == LogicalKeyboardKey.arrowRight) {
          if (epgIndex < list.length - 1) epgIndex++;
          notifyListeners();
        } else if (key == LogicalKeyboardKey.arrowDown) {
          if (down) back();
        } else if (key == LogicalKeyboardKey.arrowUp) {
          // stannar i tablån
        } else if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
          if (down) _activateEpg(currentIndex);
        } else {
          return false;
        }
        return true;
    }
  }

  /// OK/tryck på programmet i tablån: byt kanal, börja om, catch-up eller visa starttid.
  void _activateEpg(int currentIndex) {
    {
          final c = channels[stripIndex];
          final list = _programs[c.id] ?? const <GmProg>[];
          if (list.isNotEmpty) {
            final p = list[epgIndex.clamp(0, list.length - 1)];
            final now = DateTime.now();
            if (p.isOnAt(now)) {
              final target = stripIndex;
              if (target == currentIndex) {
                // Samma kanal: börja om programmet från början
                final url = GmHub.instance.startOverUrl(c.name, p.start, p.end);
                if (url == null) {
                  onMessage('Börja om finns inte för den här kanalen.');
                } else {
                  mode = GmOverlayMode.none;
                  notifyListeners();
                  unawaited(onCatchup(url, p, c, true));
                }
              } else {
                mode = GmOverlayMode.none;
                notifyListeners();
                unawaited(onTune(target));
              }
            } else if (p.isPastAt(now)) {
              final url = GmHub.instance.catchupUrl(c.name, p.start, p.end);
              if (url == null) {
                onMessage((GmHub.instance.catchupDays[GmHub.norm(c.name)] ?? 0) > 0
                    ? 'Programmet är för gammalt för catch-up.'
                    : 'Kanalen har ingen catch-up.');
              } else {
                mode = GmOverlayMode.none;
                notifyListeners();
                unawaited(onCatchup(url, p, c, false));
              }
            } else {
              onMessage('${p.name} börjar ${_hhmm(p.start)}.');
            }
          }
    }
  }

  // ---------- Pekskärm ----------

  /// Tryck på ett kanalkort: annan kanal = byt dit, samma kanal = öppna tablån.
  void tapCard(int i) {
    stripIndex = i;
    if (i == playingIndex) {
      unawaited(_ensure(i));
      _openEpg();
      return;
    }
    mode = GmOverlayMode.none;
    notifyListeners();
    unawaited(onTune(i));
  }

  /// Håll in ett kanalkort: visa kanalens tablå utan att byta.
  void longPressCard(int i) {
    stripIndex = i;
    unawaited(_ensure(i));
    _openEpg();
  }

  /// Svep i kanalraden.
  void scrollStrip(int delta) {
    final n = channels.length;
    if (n == 0) return;
    stripFirst = (stripFirst + delta).clamp(0, (n - stripFull).clamp(0, 1 << 30));
    if (stripIndex < stripFirst || stripIndex > stripFirst + stripFull - 1) stripIndex = stripFirst;
    unawaited(_ensure(stripFirst + stripFull ~/ 2));
    notifyListeners();
  }

  /// Svep eller tryck på föregående/nästa program i tablån.
  void stepEpg(int delta) {
    final list = _programs[channels[stripIndex].id] ?? const <GmProg>[];
    if (list.isEmpty) return;
    epgIndex = (epgIndex + delta).clamp(0, list.length - 1);
    notifyListeners();
  }

  /// Tryck på programmet i mitten av tablån.
  void tapProgram() => _activateEpg(playingIndex);
}

/// Lägg överst i spelarens Stack.
class GmPlayerOverlay extends StatelessWidget {
  final GmPlayerController controller;
  const GmPlayerOverlay({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final now = DateTime.now();
      final layer = switch (controller.mode) {
        GmOverlayMode.none => const SizedBox.shrink(),
        GmOverlayMode.banner => _Banner(c: controller, now: now),
        GmOverlayMode.strip => _StripLayer(c: controller, now: now, withEpg: false),
        GmOverlayMode.epg => _StripLayer(c: controller, now: now, withEpg: true),
      };
      final ch = controller.channels.isEmpty
          ? null
          : controller.channels[controller.playingIndex.clamp(0, controller.channels.length - 1)];
      if (ch == null || !controller.isRadio(ch)) return layer;
      return Positioned.fill(
        child: Stack(children: [_RadioCard(c: controller, ch: ch), layer]),
      );
    },
  );
}

class _Banner extends StatelessWidget {
  final GmPlayerController c;
  final DateTime now;
  const _Banner({required this.c, required this.now});

  @override
  Widget build(BuildContext context) {
    if (c.channels.isEmpty) return const SizedBox.shrink();
    final ch = c.channels[c.bannerIndex.clamp(0, c.channels.length - 1)];
    final p = c.nowOn(ch, now);
    final n = c.nextOn(ch.id, now);
    final logo = c.logoUrl(ch);
    // Som Sappa: under kanalens egen logga uppe i hörnet, inte ovanpå den.
    return Positioned(
      top: MediaQuery.sizeOf(context).height * 0.17,
      right: 48,
      width: 460,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              SizedBox(
                width: 100,
                height: 70,
                child: logo != null
                    ? BoundedNetworkImage(imageUrl: logo, fit: BoxFit.contain, maxWidth: 160)
                    : Center(
                        child: Text(ch.number ?? '',
                            style: const TextStyle(color: Colors.white, fontSize: 22))),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(ch.name,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      p == null
                          ? GmHub.emptyText(ppv: GmHub.instance.isPpv(ch.name))
                          : '${_hhmm(p.start)} - ${_hhmm(p.end)} ${p.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                    if (p != null) ...[
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: p.progressAt(now),
                                minHeight: 3,
                                backgroundColor: Colors.white24,
                                color: _accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(_left(p, now), style: const TextStyle(color: _muted, fontSize: 12)),
                        ],
                      ),
                    ],
                    if (n != null) ...[
                      const SizedBox(height: 5),
                      Text('${_hhmm(n.start)} - ${_hhmm(n.end)} ${n.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _muted, fontSize: 14)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StripLayer extends StatelessWidget {
  final GmPlayerController c;
  final DateTime now;
  final bool withEpg;
  const _StripLayer({required this.c, required this.now, required this.withEpg});

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      ignoring: !c.touch,
      child: GestureDetector(
        // Tryck utanför korten och tablån stänger ett steg
        behavior: HitTestBehavior.translucent,
        onTap: c.touch ? c.back : null,
        child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xE6000000), Color(0x99000000), Color(0x00000000)],
            stops: [0.0, 0.45, 0.8],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            const side = 40.0;
            const gap = 12.0;
            final w = (box.maxWidth - side * 2 - GmPlayerController.stripFull * gap) /
                (GmPlayerController.stripFull + 0.5);
            final h = w * 0.62;
            return Stack(
              children: [
                if (withEpg)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: h + 70,
                    height: 240,
                    child: _Epg(c: c, now: now, width: box.maxWidth),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: h + 34,
                  child: Center(
                    child: Text(
                        c.touch
                            ? (withEpg ? 'SVEP FÖR FLER PROGRAM · TRYCK UTANFÖR FÖR ATT STÄNGA' : 'TRYCK: BYT KANAL · HÅLL IN: TABLÅ')
                            : (withEpg ? '▼ KANALER' : '▲ TABLÅ'),
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 1)),
                  ),
                ),
                Positioned(
                  // Rutan börjar lite före första kortet: markerat kort är 5 % större och kapades annars
                  left: side - gap,
                  right: 0,
                  bottom: 24,
                  height: h + 8,
                  child: GestureDetector(
                    onHorizontalDragEnd: c.touch
                        ? (d) => c.scrollStrip((d.primaryVelocity ?? 0) < 0
                            ? GmPlayerController.stripFull - 1
                            : -(GmPlayerController.stripFull - 1))
                        : null,
                    child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      maxWidth: double.infinity,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const SizedBox(width: gap),
                          for (var i = c.stripFirst;
                              i < c.channels.length && i <= c.stripFirst + GmPlayerController.stripFull;
                              i++) ...[
                            GestureDetector(
                              onTap: c.touch ? () => c.tapCard(i) : null,
                              onLongPress: c.touch ? () => c.longPressCard(i) : null,
                              child: _ChannelCard(
                                c: c,
                                ch: c.channels[i],
                                now: now,
                                width: w,
                                height: h,
                                selected: i == c.stripIndex,
                                dim: withEpg && i != c.stripIndex,
                              ),
                            ),
                            const SizedBox(width: gap),
                          ],
                        ],
                      ),
                    ),
                  ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      ),
    ),
  );
}

class _ChannelCard extends StatelessWidget {
  final GmPlayerController c;
  final GuideChannel ch;
  final DateTime now;
  final double width;
  final double height;
  final bool selected;
  final bool dim;
  const _ChannelCard({
    required this.c,
    required this.ch,
    required this.now,
    required this.width,
    required this.height,
    required this.selected,
    required this.dim,
  });

  @override
  Widget build(BuildContext context) {
    final p = c.nowOn(ch, now);
    final n = c.nextOn(ch.id, now);
    final logo = c.logoUrl(ch);
    return Opacity(
      opacity: dim ? 0.55 : 1,
      child: AnimatedScale(
        scale: selected ? 1.05 : 1,
        duration: const Duration(milliseconds: 100),
        child: Container(
          width: width,
          height: height,
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          decoration: BoxDecoration(
            color: gmChanCard,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 3),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: logo != null
                            ? SizedBox(
                                // Hubbens duk är 3:1 med 2 % marginal: loggan blir högst 35 % av kortet
                                height: height * 0.36,
                                child: BoundedNetworkImage(imageUrl: logo, fit: BoxFit.contain, maxWidth: 240),
                              )
                            : Text(ch.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Text(ch.number ?? '',
                          style: const TextStyle(color: Colors.white70, fontSize: 8)),
                    ),
                  ],
                ),
              ),
              Text(
                p == null
                    ? GmHub.emptyText(ppv: GmHub.instance.isPpv(ch.name))
                    : '${_hhmm(p.start)} ${gmStripLive(p.name)}',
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
                        value: p?.progressAt(now) ?? 0,
                        minHeight: 2.5,
                        // PPV utan sändning: ingen rad, men höjden finns kvar så korten ligger i linje
                        backgroundColor:
                            p == null && GmHub.instance.isPpv(ch.name) ? Colors.transparent : Colors.white24,
                        color: _accent,
                      ),
                    ),
                  ),
                  if (p != null) const SizedBox(width: 6),
                  // Tom text utan program: raden behåller sin höjd, så korten ligger i linje
                  Text(p == null ? '' : _left(p, now),
                      style: const TextStyle(color: Color(0xFFD8E8F4), fontSize: 8.5)),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                n == null ? '' : '${_hhmm(n.start)} ${gmStripLive(n.name)}',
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

/// Kanalens tablå: markerat program stort i mitten, grannarna mindre på sidorna.
class _Epg extends StatelessWidget {
  final GmPlayerController c;
  final DateTime now;
  final double width;
  const _Epg({required this.c, required this.now, required this.width});

  @override
  Widget build(BuildContext context) {
    final ch = c.channels[c.stripIndex];
    final list = c.programsFor(ch.id);
    if (list == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (list.isEmpty) {
      return const Center(
        child: Text('Ingen tablå för kanalen', style: TextStyle(color: Colors.white, fontSize: 18)),
      );
    }
    final i = c.epgIndex.clamp(0, list.length - 1);
    final mainW = width * (c.touch ? 0.62 : 0.5);
    String? hintFor(GmProg p, GuideChannel ch) {
      final ok = c.touch ? 'Tryck' : 'OK';
      if (p.isOnAt(now)) {
        if (c.stripIndex != c.playingIndex) return '$ok: byt till kanalen';
        return GmHub.instance.startOverUrl(ch.name, p.start, p.end) != null ? '$ok: ↺ Börja om' : null;
      }
      if (p.isPastAt(now)) {
        return GmHub.instance.catchupUrl(ch.name, p.start, p.end) != null ? '$ok: ↻ Spela upp' : null;
      }
      return null;
    }

    final sideW = width * (c.touch ? 0.15 : 0.22);
    return GestureDetector(
      onHorizontalDragEnd: c.touch ? (d) => c.stepEpg((d.primaryVelocity ?? 0) < 0 ? 1 : -1) : null,
      child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: sideW,
          child: i > 0
              ? GestureDetector(
                  onTap: c.touch ? () => c.stepEpg(-1) : null,
                  child: _SmallProg(c: c, p: list[i - 1], now: now, alignRight: true))
              : null,
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: mainW,
          child: GestureDetector(
            onTap: c.touch ? c.tapProgram : null,
            child: _BigProg(
              c: c,
              p: list[i],
              now: now,
              hint: hintFor(list[i], ch),
            ),
          ),
        ),
        const SizedBox(width: 16),
        SizedBox(
          width: sideW,
          child: i < list.length - 1
              ? GestureDetector(
                  onTap: c.touch ? () => c.stepEpg(1) : null,
                  child: _SmallProg(c: c, p: list[i + 1], now: now, alignRight: false))
              : null,
        ),
      ],
    ),
    );
  }
}

class _BigProg extends StatelessWidget {
  final GmPlayerController c;
  final GmProg p;
  final DateTime now;
  final String? hint;
  const _BigProg({required this.c, required this.p, required this.now, this.hint});

  @override
  Widget build(BuildContext context) {
    final img = c.imageUrl(p);
    final live = p.isOnAt(now);
    final tags = <String>[
      if (p.season != null) 'Säsong ${p.season}',
      if (p.episode != null) 'Avsnitt ${p.episode}',
      ...p.genres.map(_svGenre).toSet().take(2),
    ];
    return Container(
      height: 220,
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (img != null)
            SizedBox(
              // Bilden högst 45 % av kortet, så att texten får plats även på mobil
              width: (box.maxHeight * 16 / 10).clamp(0.0, box.maxWidth * 0.45),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  c.picture(p, img, 640),
                  if (live)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: p.progressAt(now),
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                        color: _accent,
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.titleOf(p, now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    live
                        ? '${_hhmm(p.start)}–${_hhmm(p.end)} · ${_left(p, now)} kvar'
                        : p.isPastAt(now)
                            ? 'Sändes ${_hhmm(p.start)}–${_hhmm(p.end)}'
                            : '${_hhmm(p.start)}–${_hhmm(p.end)}',
                    style: const TextStyle(color: _muted, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      if (live) const _Tag('● LIVE', _live),
                      for (final t in tags) _Tag(t, _chip),
                      if (hint != null) _Tag(hint!, const Color(0xFF39C6C0)),
                    ],
                  ),
                  if (p.overview != null) ...[
                    const SizedBox(height: 6),
                    Expanded(
                      child: Text(p.overview!,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(color: Color(0xFFDCE6EE), fontSize: 13, height: 1.3)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      )),
    );
  }
}

class _SmallProg extends StatelessWidget {
  final GmPlayerController c;
  final GmProg p;
  final DateTime now;
  final bool alignRight;
  const _SmallProg({required this.c, required this.p, required this.now, required this.alignRight});

  @override
  Widget build(BuildContext context) {
    final img = c.imageUrl(p, maxWidth: 400);
    return Opacity(
      opacity: 0.75,
      child: Container(
        height: 180,
        decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: img != null
                  ? c.picture(p, img, 400)
                  : const SizedBox.expand(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.titleOf(p, now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                  Text('${_hhmm(p.start)}–${_hhmm(p.end)}',
                      style: const TextStyle(color: _muted, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  const _Tag(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)),
    child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
  );
}

/// Radio: ingen bild i strömmen, så logga och namn visas mitt på skärmen.
class _RadioCard extends StatelessWidget {
  final GmPlayerController c;
  final GuideChannel ch;
  const _RadioCard({required this.c, required this.ch});

  @override
  Widget build(BuildContext context) {
    final logo = c.logoUrl(ch);
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(colors: [Color(0xFF14324D), Color(0xFF06101A)], radius: 1.1),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 220,
                  height: 220,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(color: _chanCard, borderRadius: BorderRadius.circular(28)),
                  child: logo != null
                      ? BoundedNetworkImage(imageUrl: logo, fit: BoxFit.contain, maxWidth: 400)
                      : const Icon(Icons.radio, color: Colors.white, size: 120),
                ),
                const SizedBox(height: 22),
                Text(ch.name,
                    style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.graphic_eq, color: _accent, size: 20),
                    SizedBox(width: 8),
                    Text('Radio', style: TextStyle(color: _muted, fontSize: 18)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
