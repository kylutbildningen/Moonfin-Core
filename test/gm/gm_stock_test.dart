import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_hub.dart';
import 'package:moonfin/gm/gm_stock.dart';

/// En bild av 8 x 6 rutor i givna gråvärden.
Future<Uint8List> bild(int Function(int i) ljus) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  for (var i = 0; i < 48; i++) {
    final v = ljus(i);
    c.drawRect(Rect.fromLTWH(i % 8 * 30, i ~/ 8 * 30, 30, 30),
        Paint()..isAntiAlias = false..color = Color.fromARGB(255, v, v, v));
  }
  final image = await rec.endRecording().toImage(240, 180);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  const bas = 'http://dtil.tmsimg.com/assets/p';
  String guide(int n) => '$bas${n}_b_h8_ab.jpg?w=960&h=540';
  late Uint8List arkiv, egen;

  setUpAll(() async {
    final s = GmStock.debugFirst;
    arkiv = await bild((i) => s[i]);
    egen = await bild((i) => 255 - s[i]);
  });

  void svar(Map<String, Uint8List> bilder) =>
      GmStock.fetch = (u) async => bilder[RegExp(r'_i_(\w+)\.jpg').firstMatch(u)?[1]];

  testWidgets('avtrycket känner igen en arkivbild', (t) => t.runAsync(() async {
    expect(GmStock.isStock(await GmStock.print(arkiv)), true);
    expect(GmStock.isStock(await GmStock.print(egen)), false);
  }));

  testWidgets('bara arkivbilder: programmet saknar egen bild', (t) => t.runAsync(() async {
    svar({'h9_aa': arkiv, 'h9_ab': arkiv});
    expect(GmStock.known(guide(1)), null);
    expect(await GmStock.images(guide(1)), isEmpty);
    expect(GmStock.known(guide(1)), isEmpty);
  }));

  testWidgets('en egen bild efter arkivbilden används', (t) => t.runAsync(() async {
    svar({'h9_aa': arkiv, 'h9_ab': egen});
    expect((await GmStock.images(guide(2))).first, contains('p2_i_h9_ab'));
  }));

  testWidgets('utan textlös bild visas guidens egen', (t) => t.runAsync(() async {
    svar({});
    expect(await GmStock.images(guide(3)), [guide(3)]);
  }));

  testWidgets('fel från servern sparas inte', (t) => t.runAsync(() async {
    GmStock.fetch = (_) async => throw Exception('nere');
    expect(await GmStock.images(guide(4)), hasLength(4));
    expect(GmStock.known(guide(4)), null);
    svar({'h9_aa': arkiv});
    expect(await GmStock.images(guide(4)), isEmpty);
  }));

  testWidgets('utan egen bild visas kanalens logga eller namn', (t) async {
    await t.runAsync(() async {
      svar({'h9_aa': arkiv});
      await GmStock.images(guide(5));
    });
    await t.pumpWidget(MaterialApp(
        home: GmProgramPicture(guide: guide(5), url: guide(5), logo: null, name: 'Kanalen')));
    expect(find.text('Kanalen'), findsOneWidget);
  });

  test('platshållare: pågående prövas mot klockan, kommande mot programmets mitt', () {
    DateTime at(int h, [int m = 0]) => DateTime(2026, 12, 17, h, m);
    final tider = [(at(11), at(13)), (at(20), at(21))];
    expect(GmHub.isPlaceholder(tider, at(2), at(13), at(12)), true); // började före hubbens tid
    expect(GmHub.isPlaceholder(tider, at(13), at(14), at(12)), false);
    expect(GmHub.isPlaceholder(tider, at(20), at(21), at(12)), true);
    expect(GmHub.isPlaceholder(tider, at(21), at(22), at(12)), false);
    expect(GmHub.isPlaceholder(null, at(2), at(13), at(12)), false);
  });
}
