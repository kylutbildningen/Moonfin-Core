// Goldenmonkey: kanaler utan logga visar namnet som textlogga i tablåns loggruta.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_guide_screen.dart';
import 'package:moonfin/gm/gm_ui.dart';

void main() {
  for (final name in const ['BBC History', 'BBC Series', 'TV4', 'Movistar Plus+ Documentales']) {
    testWidgets('tablån utan logga: $name', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Center(child: SizedBox(width: 148, height: 54, child: GmGuideChannel(name: name, logoUrl: null))),
      ));
      final logo = find.descendant(of: find.byType(GmTextLogo), matching: find.text(name));
      expect(logo, findsOneWidget);
      final text = tester.widget<Text>(logo);
      expect(text.style!.fontWeight, FontWeight.w800);
      expect(text.style!.color, Colors.white);
      // Bara namnet: i loggrutan och bredvid, inget kanalnummer
      expect(find.byType(Text), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }

  test('största storleken där hela ord ryms på två rader', () {
    const box = Size(60, 34);
    final short = GmTextLogo.fit('TV4', box, 18);
    final long = GmTextLogo.fit('BBC History', box, 18);
    expect(short, 18);
    expect(long, lessThan(18));
    expect(long, greaterThanOrEqualTo(GmTextLogo.minSize));
    // Ryms inte ens i minsta storleken: minsta används och texten kortas
    expect(GmTextLogo.fit('Ettmycketlångtkanalnamnutanmellanslag', box, 18), GmTextLogo.minSize);
  });
}
