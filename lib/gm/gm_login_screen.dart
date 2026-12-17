// Goldenmonkey: inloggningen runt hubbens sidor (Live-start, Tablå, Sport, PPV).
//
//   GmGate visar inloggningsskärmen när enheten saknar token: en stor kod,
//   adressen, en QR-kod och nedräkning; koden byts av sig själv. Ett konto som
//   gått ut eller spärrats får en egen skärm. Resten av Moonfin (Polyfin)
//   har sin egen inloggning och berörs inte.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../util/platform_detection.dart';
import 'gm_auth.dart';
import 'gm_region.dart';
import 'gm_ui.dart';

const _hint = Color(0xFF9FB3C3);
const _yellow = Color(0xFFFFD54A);

TextStyle _style(double size, {FontWeight weight = FontWeight.w500, Color color = Colors.white}) =>
    TextStyle(color: color, fontSize: size, fontWeight: weight);

/// Bakgrunden, och på små skärmar rullning så att allt går att nå.
class _Page extends StatelessWidget {
  final Widget child;
  const _Page({required this.child});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: gmBg,
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -.3),
          radius: .9,
          colors: [Color(0xFF12304A), gmBg],
          stops: [0, .7],
        ),
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
              child: Center(child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Visar [child] när enheten är inloggad och kontot får användas.
class GmGate extends StatefulWidget {
  final Widget child;
  const GmGate({super.key, required this.child});

  @override
  State<GmGate> createState() => _GmGateState();
}

class _GmGateState extends State<GmGate> with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GmAuth.state.addListener(_changed);
    GmListSignal.start();
    unawaited(GmAuth.init());
    if (GmAuth.signedIn) unawaited(GmAuth.refresh());
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => unawaited(GmAuth.refresh()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GmAuth.state.removeListener(_changed);
    _timer?.cancel();
    GmListSignal.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(GmAuth.refresh());
      GmListSignal.resumed();
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => switch (GmAuth.state.value) {
    GmAuthState.unknown => const _Page(child: SizedBox.shrink()),
    GmAuthState.signedOut => const GmLoginScreen(),
    GmAuthState.expired => const GmBlockedScreen(expired: true),
    GmAuthState.disabled => const GmBlockedScreen(expired: false),
    GmAuthState.signedIn => widget.child,
  };
}

/// Knapp som går att nå med både fjärrkontroll och finger.
class _Button extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool autofocus;
  final FocusNode? focusNode;
  const _Button(this.label, this.onPressed, {super.key, this.autofocus = false, this.focusNode});

  @override
  Widget build(BuildContext context) => GmFocusable(
    autofocus: autofocus,
    focusNode: focusNode,
    onPressed: onPressed ?? () {},
    builder: (focused) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
      decoration: BoxDecoration(
        color: focused ? Colors.white : gmChip,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(label,
          style: _style(16, weight: FontWeight.w700, color: focused ? const Color(0xFF0A1420) : Colors.white)),
    ),
  );
}

/// Fråga före något som inte ska hända av misstag. Avbryt är förvalt.
Future<bool> _confirm(BuildContext context,
        {required String title, required String text, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF10202F),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: _style(22, weight: FontWeight.w700)),
                const SizedBox(height: 10),
                Text(text, style: _style(15, color: _hint)),
                const SizedBox(height: 22),
                Wrap(spacing: 14, runSpacing: 10, children: [
                  _Button('Avbryt', () => Navigator.of(context).pop(false), autofocus: true),
                  _Button(action, () => Navigator.of(context).pop(true)),
                ]),
              ],
            ),
          ),
        ),
      ),
    ) ??
    false;

/// Inloggning med enhetskod.
class GmLoginScreen extends StatefulWidget {
  const GmLoginScreen({super.key});

  @override
  State<GmLoginScreen> createState() => _GmLoginScreenState();
}

class _GmLoginScreenState extends State<GmLoginScreen> {
  GmDeviceCode? _code;
  Timer? _tick;
  Timer? _pollTimer;
  String? _notice;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _second());
    unawaited(_newCode());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _newCode() async {
    if (_loading || !mounted) return;
    _loading = true;
    _pollTimer?.cancel();
    final code = await GmAuth.requestCode(tv: PlatformDetection.isTV);
    _loading = false;
    if (!mounted) return;
    setState(() {
      _code = code;
      if (code == null) {
        _notice = 'Hubben svarar inte. Nytt försök om en stund.';
      } else if (_notice != null && _notice!.startsWith('Hubben')) {
        _notice = null;
      }
    });
    if (code == null) {
      _pollTimer = Timer(const Duration(seconds: 15), _newCode);
    } else {
      _schedule(code, code.interval);
    }
  }

  void _schedule(GmDeviceCode code, Duration wait) {
    _pollTimer?.cancel();
    _pollTimer = Timer(wait, () => _poll(code, wait));
  }

  Future<void> _poll(GmDeviceCode code, Duration wait) async {
    if (!mounted || _code != code) return;
    final res = await GmAuth.poll(code);
    if (!mounted || _code != code) return;
    switch (res) {
      case GmPoll.done:
        return; // GmGate byter skärm
      case GmPoll.pending:
      case GmPoll.offline:
        _schedule(code, wait);
      case GmPoll.slowDown:
        _schedule(code, wait + const Duration(seconds: 5));
      case GmPoll.denied:
        setState(() => _notice = 'Enheten nekades. Här är en ny kod.');
        unawaited(_newCode());
      case GmPoll.expired:
        unawaited(_newCode());
    }
  }

  void _second() {
    final code = _code;
    if (code == null || !mounted) return;
    if (DateTime.now().isAfter(code.expires)) {
      unawaited(_newCode());
    } else {
      setState(() {});
    }
  }

  String get _left {
    final code = _code;
    if (code == null) return '';
    final s = code.expires.difference(DateTime.now()).inSeconds.clamp(0, 5999);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 700 && size.width > size.height;
    final address = (code?.uri ?? 'epg.goldenmonkey.tv/aktivera').replaceFirst(RegExp(r'^https?://'), '');
    final steps = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Logga in på Live TV', style: _style(30, weight: FontWeight.w700)),
        const SizedBox(height: 14),
        Text('1.  Öppna den här adressen på mobilen eller datorn', style: _style(15, color: gmMuted)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(address, style: _style(23, weight: FontWeight.w700, color: gmAccent)),
        ),
        const SizedBox(height: 14),
        Text('2.  Logga in på ditt konto och skriv in koden', style: _style(15, color: gmMuted)),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF10202F),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF285A7D), width: 2),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(code?.userCode ?? '···· ····',
                style: _style(56, weight: FontWeight.w800).copyWith(
                    letterSpacing: 5, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ),
        const SizedBox(height: 12),
        Text(code == null ? 'Hämtar kod…' : 'Koden gäller i $_left. En ny hämtas automatiskt.',
            style: _style(13.5, color: _hint)),
        if (_notice != null) ...[
          const SizedBox(height: 6),
          Text(_notice!, style: _style(13.5, weight: FontWeight.w600, color: _yellow)),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 10, children: [
          if (!PlatformDetection.isTV)
            _Button('Öppna sidan här', code == null
                ? null
                : () => unawaited(launchUrl(Uri.parse(code.uriComplete), mode: LaunchMode.externalApplication))),
          _Button('Ny kod', () => unawaited(_newCode()), autofocus: PlatformDetection.isTV),
        ]),
      ],
    );
    final qr = Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 210,
        height: 210,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: code == null
            ? null
            : QrImageView(data: code.uriComplete, padding: EdgeInsets.zero, backgroundColor: Colors.white),
      ),
      const SizedBox(height: 10),
      Text('eller skanna med mobilens kamera', style: _style(13.5, color: _hint)),
    ]);
    return _Page(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: wide
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: steps),
                const SizedBox(width: 56),
                qr,
              ])
            : Column(mainAxisSize: MainAxisSize.min, children: [steps, const SizedBox(height: 28), qr]),
      ),
    );
  }
}

/// Kontot har gått ut eller spärrats.
class GmBlockedScreen extends StatefulWidget {
  final bool expired;
  const GmBlockedScreen({super.key, required this.expired});

  @override
  State<GmBlockedScreen> createState() => _GmBlockedScreenState();
}

class _GmBlockedScreenState extends State<GmBlockedScreen> {
  bool _busy = false;
  String? _notice;

  Future<void> _retry() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    await GmAuth.refresh();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = 'Kontot är fortfarande inte aktivt.';
    });
  }

  @override
  Widget build(BuildContext context) => _Page(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(widget.expired ? Icons.event_busy : Icons.lock_outline, size: 60, color: _yellow),
        const SizedBox(height: 18),
        Text(widget.expired ? 'Kontot har gått ut' : 'Kontot är spärrat',
            textAlign: TextAlign.center, style: _style(30, weight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text('Kontakta den som bjöd in dig.', style: _style(17, color: gmMuted)),
        if (GmAuth.account.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Konto: ${GmAuth.account}', style: _style(14, color: _hint)),
        ],
        const SizedBox(height: 26),
        Wrap(spacing: 14, runSpacing: 10, alignment: WrapAlignment.center, children: [
          _Button('Försök igen', () => unawaited(_retry()), autofocus: true),
          _Button('Logga ut', () => unawaited(GmAuth.signOut())),
        ]),
        const SizedBox(height: 14),
        Text(_busy ? 'Kontrollerar…' : (_notice ?? ''), style: _style(14, color: _hint)),
      ]),
    ),
  );
}

/// Enhetens namn, konto, giltig till och Logga ut (Konto i menyraden).
class GmAccountScreen extends StatefulWidget {
  const GmAccountScreen({super.key, this.changeRegion = GmRegion.nextRegion});

  /// Byter region i hubben; testerna byter ut den.
  final Future<bool> Function() changeRegion;

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GmAccountScreen()));

  @override
  State<GmAccountScreen> createState() => _GmAccountScreenState();
}

class _GmAccountScreenState extends State<GmAccountScreen> {
  bool _regionFailed = false;

  // Egna noder: knapparna runt omkring kommer och går med profilen, och då får
  // markeringen inte glida över till Byt region eller Logga ut.
  final _back = FocusNode(debugLabel: 'GM Tillbaka');
  final _switch = FocusNode(debugLabel: 'GM Byt profil');

  bool get _canSwitch =>
      GmRegion.choices.length > 1 && GmRegion.profile != null && GmRegion.profiles.length > 1;
  bool _couldSwitch = false;

  @override
  void initState() {
    super.initState();
    _couldSwitch = _canSwitch;
    // På TV markerar appen (FocusRouteObserver) första knappen på en ny sida, före autofocus
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canSwitch) _switch.requestFocus();
    });
    GmAuth.info.addListener(_changed);
    unawaited(GmAuth.refresh());
    unawaited(GmRegion.loadProfiles());
  }

  Future<void> _nextRegion() async {
    final p = GmRegion.profile;
    final next = GmRegion.upcoming;
    if (p == null || next == null) return;
    final sure = await _confirm(context,
        title: 'Byta region till ${GmRegion.name(next)}?',
        text: 'Profilen ${p.name} har nu ${GmRegion.name(GmRegion.choice)}. Bytet gäller även i Vesper GM.',
        action: 'Byt region');
    if (!sure || !mounted) return;
    final ok = await widget.changeRegion();
    if (mounted) setState(() => _regionFailed = !ok);
  }

  @override
  void dispose() {
    GmAuth.info.removeListener(_changed);
    _back.dispose();
    _switch.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // Profilerna kom först nu: flytta markeringen, om den inte redan flyttats
    final move = _canSwitch && !_couldSwitch && _back.hasFocus;
    _couldSwitch = _canSwitch;
    setState(() {});
    if (move) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _back.hasFocus) _switch.requestFocus();
      });
    }
  }

  Future<void> _signOut() async {
    final sure = await _confirm(context,
        title: 'Logga ut?',
        text: 'Live TV slutar fungera på den här enheten tills du loggar in igen med en ny kod.',
        action: 'Logga ut');
    if (!sure || !mounted) return;
    final nav = Navigator.of(context);
    await GmAuth.signOut();
    if (mounted) nav.maybePop();
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(children: [
      SizedBox(width: 130, child: Text(label, style: _style(15, color: _hint))),
      Expanded(
        child: Text(value.isEmpty ? '–' : value,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(17, weight: FontWeight.w600)),
      ),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final e = GmAuth.expires;
    final d = GmAuth.daysLeft;
    final until = e == null
        ? 'Tills vidare'
        : '${e.year}-${e.month.toString().padLeft(2, '0')}-${e.day.toString().padLeft(2, '0')}'
              '${d == null ? '' : d <= 0 ? '  (går ut i dag)' : '  ($d ${d == 1 ? 'dag' : 'dagar'} kvar)'}';
    return _Page(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Konto för Live TV', style: _style(30, weight: FontWeight.w700)),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                decoration: BoxDecoration(color: const Color(0xFF10202F), borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  _row('Enhetens namn', GmAuth.deviceName),
                  _row('Konto', GmAuth.account),
                  if (GmAuth.list.isNotEmpty) _row('Lista', GmAuth.list),
                  _row('Giltig till', until),
                  if (GmRegion.choices.length > 1 && GmRegion.profile != null) ...[
                    _row('Profil', GmRegion.profile!.name),
                    _row('Region',
                        '${GmRegion.name(GmRegion.choice)}${_regionFailed ? '  (gick inte att ändra)' : ''}'),
                  ],
                ]),
              ),
              const SizedBox(height: 12),
              Text('Byt namn på enheten och hantera lösenord på epg.goldenmonkey.tv/konto. '
                  'Film och serier i Polyfin har en egen inloggning.',
                  style: _style(13.5, color: _hint)),
              const SizedBox(height: 22),
              Wrap(spacing: 14, runSpacing: 10, children: [
                _Button('Tillbaka', () => Navigator.of(context).maybePop(),
                    key: const ValueKey('tillbaka'), focusNode: _back, autofocus: !_canSwitch),
                if (GmRegion.choices.length > 1 && GmRegion.profile != null) ...[
                  if (!GmRegion.profile!.kids)
                    _Button('Byt region', () => unawaited(_nextRegion()), key: const ValueKey('region')),
                  if (_canSwitch)
                    _Button('Byt profil', () => unawaited(GmRegion.nextProfile()),
                        key: const ValueKey('profil'), focusNode: _switch, autofocus: true),
                ],
                _Button('Logga ut', () => unawaited(_signOut()), key: const ValueKey('loggaut')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
