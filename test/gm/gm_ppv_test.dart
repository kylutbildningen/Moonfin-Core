import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_hub.dart';

void main() {
  int sek(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
  final slut = DateTime(2026, 12, 17, 4);
  final lineup = <String, dynamic>{
    'channels': [
      {'id': 'ppv.1', 'name': '20:00 Spurs vs. Raptors', 'group': 'PPV', 'off_air': []},
      {'id': 'svt2', 'name': 'SVT2 HD', 'group': 'Sverige', 'off_air': []},
    ],
    'former': [
      {
        'id': 'ppv.1', 'name': '01:00 Warriors vs. Pacers', 'group': 'PPV',
        'off_air': [[sek(slut), sek(slut.add(const Duration(days: 4)))]],
      },
    ],
  };

  test('PPV-kanalens gamla namn är utan sändning efter matchen', () {
    final map = GmHub.offAirByName(lineup);
    final gammal = map[GmHub.norm('01:00 Warriors vs. Pacers')];
    expect(GmHub.offAirAt(gammal, slut.add(const Duration(hours: 8))), true);
    expect(GmHub.offAirAt(gammal, slut.subtract(const Duration(hours: 1))), false);
    expect(GmHub.offAirAt(map[GmHub.norm('20:00 Spurs vs. Raptors')], slut), false);
  });

  test('äldre hubb utan gamla namn', () {
    expect(GmHub.offAirByName({'channels': lineup['channels']}), hasLength(2));
  });

  test('bara PPV visar Ingen sändning', () {
    final ppv = GmHub.ppvNames(lineup);
    expect(ppv, {GmHub.norm('01:00 Warriors vs. Pacers'), GmHub.norm('20:00 Spurs vs. Raptors')});
    expect(GmHub.emptyText(ppv: true), 'Ingen sändning');
    expect(GmHub.emptyText(ppv: false), 'Ingen tablå');
  });
}
