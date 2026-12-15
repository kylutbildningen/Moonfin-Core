// Goldenmonkey: inloggningens skärmar ska rymmas på mobil och tv, och grinden
// ska visa rätt skärm för varje läge.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_auth.dart';
import 'package:moonfin/gm/gm_login_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, size) in const [
    ('mobil', Size(360, 740)),
    ('mobil liggande', Size(740, 360)),
    ('tv', Size(960, 540)),
  ]) {
    testWidgets('grinden på $name', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      GmAuth.state.value = GmAuthState.signedOut;
      await tester.pumpWidget(const MaterialApp(home: GmGate(child: Text('INNEHÅLL'))));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Logga in på Live TV'), findsOneWidget);
      expect(find.text('epg.goldenmonkey.tv/aktivera'), findsOneWidget);
      expect(find.text('INNEHÅLL'), findsNothing);

      GmAuth.state.value = GmAuthState.expired;
      await tester.pump();
      expect(find.text('Kontot har gått ut'), findsOneWidget);

      GmAuth.state.value = GmAuthState.disabled;
      await tester.pump();
      expect(find.text('Kontot är spärrat'), findsOneWidget);

      GmAuth.state.value = GmAuthState.signedIn;
      await tester.pump();
      expect(find.text('INNEHÅLL'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const MaterialApp(home: GmAccountScreen()));
      await tester.pump();
      expect(find.text('Logga ut'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
    });
  }
}
