// GM: avsnittets sändningsdatum, "sändes 11 juli 2025".
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_aired.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);

  test('datumet skrivs på svenska', () {
    expect(gmAired(DateTime.utc(2025, 7, 11), now: now), 'sändes 11 juli 2025');
    expect(
      gmAired(DateTime.utc(2022, 11, 16), now: now),
      'sändes 16 november 2022',
    );
  });

  test('saknas datum visas ingenting', () {
    expect(gmAired(null, now: now), isNull);
    expect(gmAiredRaw(null, now: now), isNull);
    expect(gmAiredRaw('', now: now), isNull);
    expect(gmAiredRaw('okänt', now: now), isNull);
    expect(gmAired(DateTime.utc(1), now: now), isNull);
  });

  test('ett datum som inte har varit än visas inte, dagens visas', () {
    expect(gmAired(DateTime.utc(2027, 1, 1), now: now), isNull);
    expect(
      gmAired(DateTime.utc(2026, 12, 19), now: now),
      'sändes 19 december 2026',
    );
  });

  test('serverns midnatt i UTC ger rätt dag oavsett tidszon', () {
    expect(
      gmAiredRaw('2025-07-11T00:00:00.0000000Z', now: now),
      'sändes 11 juli 2025',
    );
    // Samma ögonblick läst i lokal tid ska ge samma dag.
    expect(
      gmAired(DateTime.utc(2025, 7, 11).toLocal(), now: now),
      'sändes 11 juli 2025',
    );
  });

  test('raden i spelaren får datumet sist, eller lämnas orörd', () {
    expect(
      gmWithAired('S1:E1 - Ett bultande hjärta', 'sändes 11 juli 2025'),
      'S1:E1 - Ett bultande hjärta · sändes 11 juli 2025',
    );
    expect(gmWithAired('S1:E1 - Namn', null), 'S1:E1 - Namn');
    expect(gmWithAired('', 'sändes 11 juli 2025'), '');
  });
}
