import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_hub.dart';
import 'package:moonfin/gm/gm_region.dart';

void main() {
  const all = [
    GmHubProfile(1, 'Barn', true, 'SE'),
    GmHubProfile(2, 'Anna', false, 'SE'),
    GmHubProfile(3, 'Gäst', false, 'ALLA'),
  ];

  test('profilen: den valda, annars samma namn, annars första vuxna', () {
    expect(GmRegion.pickProfile(all, 3, 'anna')!.id, 3);
    expect(GmRegion.pickProfile(all, null, 'gäst')!.id, 3);
    expect(GmRegion.pickProfile(all, 99, 'okänd')!.id, 2);
    expect(GmRegion.pickProfile(const [], null, ''), null);
  });

  test('utan Spanien på kontot finns bara Sverige', () {
    expect((GmRegion.choice, GmRegion.current, GmRegion.mixed), ('SE', 'SE', false));
    expect(GmRegion.tabs, isEmpty);
    expect(GmRegion.leagues, isEmpty);
  });

  test('kanalerna från hubben', () {
    final c = GmRegion.parseChannels({
      'channels': [
        {
          'number': 1,
          'token': 'abc',
          'name': 'La 1',
          'logo': '',
          'group': 'ES · Nacionales',
          'programs': [
            {'start': 2000, 'stop': 3000, 'title': 'B'},
            {'start': 1000, 'stop': 2000, 'title': 'A'},
          ],
        }
      ],
    }).single;
    expect(c.group, 'Nacionales');
    final t = DateTime.fromMillisecondsSinceEpoch(1500 * 1000);
    expect((c.onAt(t)!.title, c.after(t)!.title), ('A', 'B'));
  });

  test('platshållartiderna från hubben', () {
    DateTime at(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
    final w = GmHub.parseOffAir([
      [1000, 2000],
      [5000, 6000],
    ]);
    expect(GmHub.offAirAt(w, at(999)), isFalse);
    expect(GmHub.offAirAt(w, at(1000)), isTrue);
    expect(GmHub.offAirAt(w, at(2000)), isFalse);
    expect(GmHub.offAirAt(w, at(5500)), isTrue);
    expect(GmHub.parseOffAir(null), isEmpty);
    expect(GmHub.offAirAt(null, at(1)), isFalse);
  });
}
