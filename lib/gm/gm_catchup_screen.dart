// Goldenmonkey: uppspelning av ett sänt program via hubbens /catchup/.
//
// Egen enkel spelare eftersom programmet inte är ett objekt i Polyfin.
// Android: Media3 (ExoPlayer) på appens egen videoyta. Övriga: media_kit.
//
// Spolning: leverantörens timeshift ger en lång .ts utan sökbarhet, så ett hopp
// hämtar programmet på nytt från den nya tidpunkten (start= i hubbens adress).
// Tryck samlas ihop och skickas efter en kort paus, så många tryck blir ett hopp.
//
//   OK / Play-Paus    paus och spela
//   Vänster / höger   1 min bakåt / framåt (håll in: 5 min per steg)
//   Spola / FF        5 min bakåt / framåt
//   Pil upp/ned       visa info och tidslinje
//   Bakåt             stäng
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';

import '../playback/media3_player_backend.dart';
import '../util/platform_detection.dart';
import 'gm_hub.dart';

const _accent = Color(0xFF4FD1C5);
const _panel = Color(0xE60B1724);
const _muted = Color(0xFFB9C9D6);

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _dur(Duration d) {
  final a = d.abs();
  final h = a.inHours;
  final m = a.inMinutes % 60;
  final s = a.inSeconds % 60;
  return h > 0
      ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
      : '$m:${s.toString().padLeft(2, '0')}';
}

class GmCatchupScreen extends StatefulWidget {
  /// Strömmens väg i hubben (/catchup/...); biljetten hämtas vid uppspelning.
  final String url;
  final String title;
  final String channelName;
  final DateTime start;
  final DateTime end;

  /// "Börja om" på ett program som pågår: man kan inte spola förbi nuet, och
  /// när strömmen tar slut går man tillbaka till live.
  final bool live;

  const GmCatchupScreen({
    super.key,
    required this.url,
    required this.title,
    required this.channelName,
    required this.start,
    required this.end,
    this.live = false,
  });

  /// Öppnar spelaren; returnerar när den stängs.
  static Future<void> open(
    BuildContext context, {
    required String url,
    required String title,
    required String channelName,
    required DateTime start,
    required DateTime end,
    bool live = false,
  }) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GmCatchupScreen(
          url: url,
          title: title,
          channelName: channelName,
          start: start,
          end: end,
          live: live,
        ),
      ));

  @override
  State<GmCatchupScreen> createState() => _GmCatchupScreenState();
}

class _GmCatchupScreenState extends State<GmCatchupScreen> {
  static bool get _useMedia3 =>
      PlatformDetection.isAndroid && GetIt.instance.isRegistered<Media3PlayerBackend>();
  late final bool _m3 = _useMedia3;
  Media3PlayerBackend get _media3 => GetIt.instance<Media3PlayerBackend>();
  late final Player? _player = _m3 ? null : Player();
  late final VideoController? _video = _m3 ? null : VideoController(_player!);

  final _focus = FocusNode(debugLabel: 'gm-catchup');
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _playing = false;
  bool _infoVisible = true;
  bool _buffering = true;
  String? _error;
  Timer? _hide;

  /// Var i programmet (från programstart) den pågående strömmen börjar.
  /// Första adressen börjar en minut före start.
  Duration _base = const Duration(minutes: -1);

  /// Spelarens position i den pågående strömmen.
  Duration _pos = Duration.zero;

  /// Väntande hopp (från programstart) medan tryck samlas ihop.
  Duration? _target;
  Timer? _commit;
  bool _ended = false;

  Duration get _total => widget.end.difference(widget.start);
  Duration get _current => _base + _pos;

  @override
  void initState() {
    super.initState();
    if (_m3) {
      final b = _media3;
      _subs
        ..add(b.bufferingStream.listen((v) {
          if (mounted) setState(() => _buffering = v);
        }))
        ..add(b.playingStream.listen((v) {
          if (mounted) setState(() => _playing = v);
        }))
        ..add(b.positionStream.listen(_onPosition))
        ..add(b.completedStream.listen((done) {
          if (done) _onEnded();
        }))
        ..add(b.errorStream.listen((e) {
          if (mounted) setState(() => _error = (e['message'] ?? e['error'] ?? e).toString());
        }));
    } else {
      final p = _player!;
      _subs
        ..add(p.stream.buffering.listen((v) {
          if (mounted) setState(() => _buffering = v);
        }))
        ..add(p.stream.playing.listen((v) {
          if (mounted) setState(() => _playing = v);
        }))
        ..add(p.stream.position.listen(_onPosition))
        ..add(p.stream.completed.listen((done) {
          if (done) _onEnded();
        }))
        ..add(p.stream.error.listen((e) {
          if (mounted && e.isNotEmpty) setState(() => _error = e);
        }));
    }
    unawaited(_openUrl(widget.url));
    _scheduleHide();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _commit?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _focus.dispose();
    if (_m3) {
      unawaited(_media3.stop());
    } else {
      unawaited(_player!.dispose());
    }
    super.dispose();
  }

  void _onPosition(Duration p) {
    if (!mounted) return;
    setState(() {
      _pos = p;
      if (_buffering && p > Duration.zero) _buffering = false;
    });
    if (_current >= _total + const Duration(minutes: 2)) _onEnded();
  }

  void _onEnded() {
    if (!mounted || _ended) return;
    if (widget.live) {
      // Ikapp med sändningen: tillbaka till live-spelaren
      _ended = true;
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _ended = true);
    _showInfo(keep: true);
  }

  int _opening = 0;

  Future<void> _openUrl(String path) async {
    final mine = ++_opening;
    final String url;
    try {
      url = await GmHub.playUrl(path);
    } catch (e) {
      if (mounted && mine == _opening) {
        setState(() {
          _buffering = false;
          _error = e is GmHubException ? e.message : 'Hubben svarar inte.';
        });
      }
      return;
    }
    // Stängd, eller ett nyare hopp medan biljetten hämtades
    if (!mounted || mine != _opening) return;
    if (_m3) {
      await _media3.play({'url': url, 'container': 'ts', 'itemName': widget.title});
    } else {
      await _player!.open(Media(url));
    }
  }

  /// Hubbens adress med ny start och längd (resten av programmet + marginal).
  String _urlAt(Duration offset) {
    final from = widget.start.add(offset);
    final minutes = widget.end.difference(from).inMinutes + 4;
    final u = Uri.parse(widget.url);
    return u.replace(queryParameters: {
      ...u.queryParameters,
      'start': '${from.millisecondsSinceEpoch ~/ 1000}',
      'dur': '${minutes.clamp(2, 600)}',
    }).toString();
  }

  void _seekBy(Duration delta) {
    var max = _total - const Duration(seconds: 30);
    if (widget.live) {
      final edge = DateTime.now().difference(widget.start) - const Duration(seconds: 45);
      if (edge < max) max = edge;
    }
    var t = (_target ?? _current) + delta;
    if (t < Duration.zero) t = Duration.zero;
    if (t > max) t = max;
    setState(() => _target = t);
    _showInfo(keep: true);
    _commit?.cancel();
    _commit = Timer(const Duration(milliseconds: 900), _commitSeek);
  }

  Future<void> _commitSeek() async {
    final t = _target;
    if (t == null || !mounted) return;
    setState(() {
      _base = t;
      _pos = Duration.zero;
      _target = null;
      _buffering = true;
      _ended = false;
      _error = null;
    });
    _scheduleHide();
    await _openUrl(_urlAt(t));
  }

  Future<void> _toggle() async {
    if (_m3) {
      _playing ? await _media3.pause() : await _media3.resume();
    } else {
      await _player!.playOrPause();
    }
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 5), () {
      if (mounted && _target == null && !_ended) setState(() => _infoVisible = false);
    });
  }

  void _showInfo({bool keep = false}) {
    setState(() => _infoVisible = true);
    if (keep) {
      _hide?.cancel();
    } else {
      _scheduleHide();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      final step = Duration(minutes: repeat ? 5 : 1);
      _seekBy(k == LogicalKeyboardKey.arrowLeft ? -step : step);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaRewind || k == LogicalKeyboardKey.mediaFastForward) {
      const step = Duration(minutes: 5);
      _seekBy(k == LogicalKeyboardKey.mediaRewind ? -step : step);
      return KeyEventResult.handled;
    }
    if (repeat) return KeyEventResult.handled;
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause ||
        k == LogicalKeyboardKey.space) {
      if (_ended) {
        // Slut: OK börjar om från början
        _target = Duration.zero;
        unawaited(_commitSeek());
      } else {
        unawaited(_toggle());
        _showInfo();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      unawaited(_m3 ? _media3.resume() : _player!.play());
      _showInfo();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      unawaited(_m3 ? _media3.pause() : _player!.pause());
      _showInfo();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.info) {
      _showInfo();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final total = _total;
    final shown = _target ?? _current;
    final clamped = shown < Duration.zero ? Duration.zero : (shown > total ? total : shown);
    final progress = total.inSeconds <= 0 ? 0.0 : clamped.inSeconds / total.inSeconds;
    final wall = widget.start.add(clamped);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_m3)
              const Media3VideoView(fill: Colors.black)
            else
              Video(controller: _video!, controls: NoVideoControls),
            if ((_buffering || _target != null) && _error == null && !_ended)
              const Center(child: CircularProgressIndicator()),
            if (_error != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  margin: const EdgeInsets.symmetric(horizontal: 80),
                  decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    'Catch-up gick inte att spela upp.\n$_error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 18),
                  ),
                ),
              ),
            if (_infoVisible)
              Positioned(
                left: 48,
                right: 48,
                bottom: 36,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                  decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(12)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _ended ? Icons.replay : (_playing ? Icons.play_arrow : Icons.pause),
                            color: Colors.white,
                            size: 30,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(widget.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(
                                  _ended
                                      ? 'Programmet är slut · OK börjar om'
                                      : widget.live
                                          ? '${widget.channelName} · ${_hhmm(widget.start)}–${_hhmm(widget.end)} · ${DateTime.now().difference(widget.start.add(clamped)).inMinutes} min efter live'
                                          : '${widget.channelName} · sändes ${_hhmm(widget.start)}–${_hhmm(widget.end)}',
                                  style: const TextStyle(color: _muted, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: const Color(0xFF39C6C0), borderRadius: BorderRadius.circular(6)),
                            child: Text(widget.live ? '↺ BÖRJA OM' : '↻ CATCH-UP',
                                style: const TextStyle(
                                    color: Color(0xFF0A1420), fontSize: 12, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text(_dur(clamped),
                                style: const TextStyle(color: Colors.white, fontSize: 13)),
                          ),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: progress.clamp(0.0, 1.0),
                                minHeight: 5,
                                backgroundColor: Colors.white24,
                                color: _target != null ? Colors.white : _accent,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            child: Text(_dur(total),
                                textAlign: TextAlign.right,
                                style: const TextStyle(color: _muted, fontSize: 13)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _target != null
                            ? 'Hoppar till ${_hhmm(wall)} …'
                            : widget.live
                                ? '◀ ▶ 1 min (håll in: 5 min)   ·   OK paus   ·   Bakåt: tillbaka till live'
                                : '◀ ▶ 1 min (håll in: 5 min)   ·   OK paus   ·   Sänt ${_hhmm(wall)}',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
