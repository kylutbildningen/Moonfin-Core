// Goldenmonkey: uppspelning av ett sänt program via hubbens /catchup/.
//
// Egen enkel spelare (media_kit) eftersom programmet inte är ett objekt i
// Polyfin. OK = paus/spela, Bakåt = stäng. Strömmen kommer som en lång .ts
// från leverantörens timeshift, så spolning stöds inte än.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';

import '../playback/media3_player_backend.dart';
import '../util/platform_detection.dart';

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class GmCatchupScreen extends StatefulWidget {
  final String url;
  final String title;
  final String channelName;
  final DateTime start;
  final DateTime end;

  const GmCatchupScreen({
    super.key,
    required this.url,
    required this.title,
    required this.channelName,
    required this.start,
    required this.end,
  });

  /// Öppnar spelaren; returnerar när den stängs.
  static Future<void> open(
    BuildContext context, {
    required String url,
    required String title,
    required String channelName,
    required DateTime start,
    required DateTime end,
  }) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => GmCatchupScreen(
          url: url,
          title: title,
          channelName: channelName,
          start: start,
          end: end,
        ),
      ));

  @override
  State<GmCatchupScreen> createState() => _GmCatchupScreenState();
}

class _GmCatchupScreenState extends State<GmCatchupScreen> {
  // Android: ExoPlayer (Media3) som appen redan använder, på dess egen videoyta.
  // Övriga plattformar: media_kit med Flutter-textur.
  static bool get _useMedia3 =>
      PlatformDetection.isAndroid && GetIt.instance.isRegistered<Media3PlayerBackend>();
  late final bool _m3 = _useMedia3;
  Media3PlayerBackend get _media3 => GetIt.instance<Media3PlayerBackend>();
  late final Player? _player = _m3 ? null : Player();
  late final VideoController? _video = _m3 ? null : VideoController(_player!);
  bool _playing = false;
  final _focus = FocusNode(debugLabel: 'gm-catchup');
  bool _infoVisible = true;
  bool _buffering = true;
  String? _error;
  Timer? _hide;
  final List<StreamSubscription<dynamic>> _subs = [];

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
        ..add(b.positionStream.listen((pos) {
          if (mounted && _buffering && pos > Duration.zero) setState(() => _buffering = false);
        }))
        ..add(b.errorStream.listen((e) {
          if (mounted) setState(() => _error = (e['message'] ?? e['error'] ?? e).toString());
        }));
      unawaited(b.play({'url': widget.url, 'container': 'ts', 'itemName': widget.title}));
    } else {
      final p = _player!;
      _subs
        ..add(p.stream.buffering.listen((v) {
          if (mounted) setState(() => _buffering = v);
        }))
        ..add(p.stream.playing.listen((v) {
          if (mounted) setState(() => _playing = v);
        }))
        ..add(p.stream.error.listen((e) {
          if (mounted && e.isNotEmpty) setState(() => _error = e);
        }));
      unawaited(p.open(Media(widget.url)));
    }
    _scheduleHide();
  }

  @override
  void dispose() {
    _hide?.cancel();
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
      if (mounted) setState(() => _infoVisible = false);
    });
  }

  void _showInfo() {
    setState(() => _infoVisible = true);
    _scheduleHide();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause ||
        k == LogicalKeyboardKey.space) {
      unawaited(_toggle());
      _showInfo();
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
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.info) {
      _showInfo();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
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
            if (_buffering && _error == null) const Center(child: CircularProgressIndicator()),
            if (_error != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  margin: const EdgeInsets.symmetric(horizontal: 80),
                  decoration: BoxDecoration(
                      color: const Color(0xE60B1724), borderRadius: BorderRadius.circular(12)),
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
                child: Builder(
                  builder: (context) => Container(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                    decoration: BoxDecoration(
                      color: const Color(0xE60B1724),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(_playing ? Icons.play_arrow : Icons.pause,
                            color: Colors.white, size: 30),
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
                                '${widget.channelName} · sändes ${_hhmm(widget.start)}–${_hhmm(widget.end)}',
                                style: const TextStyle(color: Color(0xFFB9C9D6), fontSize: 14),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: const Color(0xFF39C6C0), borderRadius: BorderRadius.circular(6)),
                          child: const Text('↻ CATCH-UP',
                              style: TextStyle(color: Color(0xFF0A1420), fontSize: 12, fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
