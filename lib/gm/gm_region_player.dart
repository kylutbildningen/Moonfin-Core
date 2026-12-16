// Goldenmonkey: direktsänd kanal som spelas från hubben (/play/<token>.ts),
// för regioner som inte finns i Polyfin. Inget arkiv: ingen spolning och
// ingen "Börja om".
//
//   OK / upp / ned    visa kanalremsan
//   Vänster / höger   välj kanal i remsan, OK byter
//   Kanal + / -       nästa och förra kanalen
//   Bakåt             stäng remsan, sedan spelaren
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moonfin_native_video/moonfin_native_video.dart';

import '../playback/media3_player_backend.dart';
import '../ui/widgets/bounded_network_image.dart';
import '../util/platform_detection.dart';
import 'gm_hub.dart';
import 'gm_region.dart';
import 'gm_ui.dart';

class GmRegionPlayer extends StatefulWidget {
  const GmRegionPlayer({super.key, required this.channels, required this.index});
  final List<GmHubChannel> channels;
  final int index;

  /// Spelar kanalen [token] i [region]; övriga kanaler i regionen går att byta till.
  static Future<void> open(BuildContext context,
      {required String region, required String token, required String name}) async {
    List<GmHubChannel> all;
    try {
      all = await GmRegion.channels(region);
    } catch (_) {
      all = const [];
    }
    if (!context.mounted) return;
    var i = all.indexWhere((c) => c.token == token);
    if (i < 0) {
      all = [GmHubChannel(0, token, name, '', '', const [])];
      i = 0;
    }
    await Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute<void>(builder: (_) => GmRegionPlayer(channels: all, index: i)));
  }

  @override
  State<GmRegionPlayer> createState() => _GmRegionPlayerState();
}

class _GmRegionPlayerState extends State<GmRegionPlayer> {
  late final bool _m3 =
      PlatformDetection.isAndroid && GetIt.instance.isRegistered<Media3PlayerBackend>();
  Media3PlayerBackend get _media3 => GetIt.instance<Media3PlayerBackend>();
  late final Player? _player = _m3 ? null : Player();
  late final VideoController? _video = _m3 ? null : VideoController(_player!);

  final _focus = FocusNode(debugLabel: 'gm-region');
  final List<StreamSubscription<dynamic>> _subs = [];
  late int _index = widget.index;
  late int _pick = widget.index;
  bool _strip = true;
  bool _buffering = true;
  String? _error;
  int _opening = 0;
  int _fails = 0;
  bool _retrying = false;
  Timer? _hide;
  Timer? _retry;

  GmHubChannel get _channel => widget.channels[_index];

  @override
  void initState() {
    super.initState();
    void buffering(bool v) {
      if (mounted) setState(() => _buffering = v);
    }

    void position(Duration p) {
      if (p <= Duration.zero || _retrying) return;
      if (p > const Duration(seconds: 10)) _fails = 0;
      if (mounted && (_buffering || _error != null)) {
        setState(() {
          _buffering = false;
          _error = null;
        });
      }
    }

    if (_m3) {
      final b = _media3;
      _subs
        ..add(b.bufferingStream.listen(buffering))
        ..add(b.positionStream.listen(position))
        ..add(b.completedStream.listen((done) {
          if (done) _again();
        }))
        ..add(b.errorStream.listen((_) => _again()));
    } else {
      final s = _player!.stream;
      _subs
        ..add(s.buffering.listen(buffering))
        ..add(s.position.listen(position))
        ..add(s.completed.listen((done) {
          if (done) _again();
        }))
        ..add(s.error.listen((e) {
          if (e.isNotEmpty) _again();
        }));
    }
    unawaited(_open());
    _scheduleHide();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _retry?.cancel();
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

  Future<void> _open() async {
    final mine = ++_opening;
    try {
      final url = await GmHub.playUrl('/play/${_channel.token}.ts');
      if (!mounted || mine != _opening) return;
      _retrying = false;
      if (_m3) {
        await _media3.play({'url': url, 'container': 'ts', 'itemName': _channel.name});
      } else {
        await _player!.open(Media(url));
      }
    } on GmHubException catch (e) {
      if (mounted && mine == _opening) _fail(e.message);
    } catch (_) {
      if (mounted && mine == _opening) {
        _retrying = false;
        _again();
      }
    }
  }

  void _fail(String message) => setState(() {
        _buffering = false;
        _error = message;
      });

  /// Sändningen bröts: öppna igen, högst fyra gånger i rad.
  void _again() {
    if (!mounted || _retrying) return;
    if (_fails >= 4) {
      _fail('Kanalen svarar inte just nu.');
      return;
    }
    _fails++;
    _retrying = true;
    setState(() => _buffering = true);
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _fails), () {
      if (mounted) unawaited(_open());
    });
  }

  void _tune(int i) {
    final n = widget.channels.length;
    _retry?.cancel();
    setState(() {
      _index = _pick = (i + n) % n;
      _fails = 0;
      _retrying = true;
      _error = null;
      _buffering = true;
    });
    _show();
    unawaited(_open());
  }

  void _show() {
    if (!_strip) _pick = _index;
    setState(() => _strip = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _strip = false);
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      if (_strip) {
        final n = widget.channels.length;
        _pick = (_pick + (k == LogicalKeyboardKey.arrowLeft ? -1 : 1) + n) % n;
      }
      _show();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.channelDown) {
      if (!repeat) _tune(_index + (k == LogicalKeyboardKey.channelUp ? 1 : -1));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
      if (repeat) return KeyEventResult.handled;
      if (_error != null) {
        _tune(_strip ? _pick : _index);
      } else if (_strip && _pick != _index) {
        _tune(_pick);
      } else {
        _show();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.info) {
      _show();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_strip || _error != null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) setState(() => _strip = false);
    },
    child: Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          onTap: _show,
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
                    decoration:
                        BoxDecoration(color: const Color(0xE60B1724), borderRadius: BorderRadius.circular(12)),
                    child: Text('${_error!}\nOK försöker igen.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 18)),
                  ),
                ),
              if (_strip) Positioned(left: 0, right: 0, bottom: 0, child: _buildStrip(context)),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildStrip(BuildContext context) {
    final now = DateTime.now();
    final c = widget.channels[_pick];
    final p = c.onAt(now);
    final next = c.after(now);
    final n = widget.channels.length;
    final side = n >= 7 ? 3 : (n - 1) ~/ 2;
    return Container(
      padding: const EdgeInsets.fromLTRB(48, 40, 48, 28),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xF206101A), Color(0xCC06101A), Color(0x0006101A)],
            stops: [0, .7, 1]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(p?.title ?? c.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: gmAccent, fontSize: 28, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
            [
              c.name,
              if (p != null) '${gmHhmm(p.start)}–${gmHhmm(p.end)}',
              if (next != null) 'Sedan ${gmHhmm(next.start)} ${next.title}',
            ].join('   '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 14),
        Row(children: [
          for (var d = -side; d <= side; d++)
            Expanded(
              child: GestureDetector(
                onTap: () => _tune(_pick + d),
                child: _card(widget.channels[(_pick + d + n) % n], selected: d == 0),
              ),
            ),
        ]),
      ]),
    );
  }

  Widget _card(GmHubChannel c, {required bool selected}) => Container(
    height: 76,
    margin: const EdgeInsets.symmetric(horizontal: 5),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: gmChanCard,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 3),
    ),
    child: Center(
      child: c.logo.isEmpty
          ? Text(c.name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700))
          : BoundedNetworkImage(imageUrl: c.logo, fit: BoxFit.contain, maxWidth: 240),
    ),
  );
}
