import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_hero.dart';
import 'package:moonfin/gm/gm_region.dart';

void main() {
  test('heron: bilden utan text först, affischer aldrig', () {
    const a = 'http://dtil.tmsimg.com/assets/p17416_v_h8_ba.jpg?w=960&h=540';
    expect(gmHeroImages(a), [
      for (final v in ['h9_aa', 'h9_ab', 'h11_aa'])
        'http://dtil.tmsimg.com/assets/p17416_i_$v.jpg?w=1440&h=1080',
      a,
    ]);
    const i = 'http://dtil.tmsimg.com/assets/p186860_i_h8_ab.jpg?w=960&h=540';
    expect(gmHeroImages(i), [i]);
    expect(gmHeroImages('https://estatico.emisiondof6.com/x.jpg'), isEmpty);
    expect(gmHeroImages(null), isEmpty);
    expect(gmHeroImages(''), isEmpty);
  });

  test('guidens bild hittas på starttid, eller på titel när tiden skiljer lite', () {
    DateTime at(int min) => DateTime(2026, 12, 17, 11, min);
    final tabla = [
      GmHubProgram(at(0), at(30), 'A', '', 'a.jpg'),
      GmHubProgram(at(30), at(59), 'B', '', ''),
    ];
    expect(GmRegion.findImage(tabla, 'Annat namn', at(1)), 'a.jpg');
    expect(GmRegion.findImage(tabla, 'A', at(10)), 'a.jpg');
    expect(GmRegion.findImage(tabla, 'C', at(10)), null);
    expect(GmRegion.findImage(tabla, 'B', at(30)), null);
    final korta = [for (final m in [0, 10, 20]) GmHubProgram(at(m), at(m + 10), 'Pingu', '', '$m.jpg')];
    expect(GmRegion.findImage(korta, 'Pingu', at(20)), '20.jpg');
  });
}
