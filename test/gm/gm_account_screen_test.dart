// Goldenmonkey: Konto för Live TV. Markeringen startar och stannar på Byt profil,
// och Byt region och Logga ut kräver en bekräftelse där Avbryt är förvalt.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_auth.dart';
import 'package:moonfin/gm/gm_login_screen.dart';
import 'package:moonfin/gm/gm_region.dart';
import 'package:moonfin/ui/navigation/focus_route_observer.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _martin = GmHubProfile(1, 'Martin', false, 'SE');
const _barn = GmHubProfile(2, 'Barn', true, 'SE');
const _gemensam = GmHubProfile(3, 'Gemensam', false, 'SE');

/// Texten på knappen som är markerad.
String _focused() {
  final context = FocusManager.instance.primaryFocus!.context!;
  final texts = <String>[];
  void visit(Element e) {
    if (e.widget is Text) texts.add((e.widget as Text).data ?? '');
    e.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  return texts.join('|');
}

void _show(GmHubProfile? p) {
  GmRegion.profile = p;
  GmAuth.info.value++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    GmAuth.state.value = GmAuthState.signedIn;
    GmRegion.account = const ['SE', 'ES'];
    GmRegion.profiles = const [_martin, _barn, _gemensam];
    GmRegion.profile = _martin;
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(960, 540), Future<bool> Function()? changeRegion}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Testtypsnittet är brett: med mindre text ligger knapparna på en rad som på boxen
    tester.platformDispatcher.textScaleFactorTestValue = .4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
        home: changeRegion == null ? const GmAccountScreen() : GmAccountScreen(changeRegion: changeRegion)));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  for (final p in const [_martin, _barn, _gemensam]) {
    testWidgets('markeringen startar på Byt profil: ${p.name}', (tester) async {
      GmRegion.profile = p;
      await open(tester);
      expect(_focused(), 'Byt profil');
    });
  }

  testWidgets('markeringen startar på Byt profil när sidan öppnas i appen på TV', (tester) async {
    // På TV markerar FocusRouteObserver annars första knappen på varje ny sida
    PlatformDetection.setTvMode(true);
    addTearDown(() => PlatformDetection.setTvMode(false));
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [FocusRouteObserver()],
      home: Builder(
        builder: (context) => TextButton(
            autofocus: true, onPressed: () => GmAccountScreen.open(context), child: const Text('Konto'))),
    ));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Konto för Live TV'), findsOneWidget);
    expect(_focused(), 'Byt profil');
  });

  testWidgets('markeringen stannar på Byt profil genom alla profiler', (tester) async {
    await open(tester);
    for (final p in const [_barn, _gemensam, _martin, _barn]) {
      _show(p);
      await tester.pumpAndSettle();
      expect(find.text(p.name), findsWidgets);
      expect(_focused(), 'Byt profil', reason: p.name);
    }
  });

  testWidgets('profilerna kommer efter att sidan öppnats', (tester) async {
    GmRegion.profiles = const [];
    GmRegion.profile = null;
    await open(tester);
    expect(_focused(), 'Tillbaka');
    GmRegion.profiles = const [_martin, _barn];
    _show(_martin);
    await tester.pumpAndSettle();
    expect(_focused(), 'Byt profil');
  });

  testWidgets('Logga ut: Avbryt är förvalt och loggar inte ut', (tester) async {
    await open(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'Logga ut');
    await key(tester, LogicalKeyboardKey.enter);
    expect(_focused(), 'Avbryt');
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Avbryt'), findsNothing);
    expect(GmAuth.state.value, GmAuthState.signedIn);
    expect(_focused(), 'Logga ut');
  });

  testWidgets('Logga ut: loggar ut efter bekräftelse', (tester) async {
    await open(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'Logga ut');
    await key(tester, LogicalKeyboardKey.enter);
    expect(GmAuth.state.value, GmAuthState.signedOut);
  });

  testWidgets('Byt region: Avbryt är förvalt, bytet görs först efter bekräftelse', (tester) async {
    var calls = 0;
    await open(tester, changeRegion: () async {
      calls++;
      return true;
    });
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'Byt region');
    await key(tester, LogicalKeyboardKey.enter);
    expect(_focused(), 'Avbryt');
    expect(find.text('Byta region till Spanien?'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(calls, 0);
    expect(_focused(), 'Byt region');

    await key(tester, LogicalKeyboardKey.enter);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'Byt region');
    await key(tester, LogicalKeyboardKey.enter);
    expect(calls, 1);
  });

  testWidgets('bekräftelsen ryms på mobil', (tester) async {
    for (final size in const [Size(360, 740), Size(740, 360)]) {
      await open(tester, size: size);
      await tester.ensureVisible(find.text('Logga ut'));
      await tester.tap(find.text('Logga ut'));
      await tester.pumpAndSettle();
      expect(find.text('Avbryt'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Avbryt'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });
}
