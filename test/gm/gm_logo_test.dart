import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/gm/gm_hub.dart';

// Hubbens loggor utanför hemnätet (2026-12-18): kontots publika adresser gäller överallt,
// hemnätets bara hemma.
void main() {
  const local = 'http://192.168.1.194:8091';
  const hemma = '$local/logos/_SVT1HD_.SVT1.HD.se.8cd211f9.png';
  const publik = 'https://epg.example/live/logo/35.abc/_SVT1HD_.SVT1.HD.se.8cd211f9.png';

  test('hemma gäller alla adresser', () {
    expect(GmHub.logoReachable(hemma, home: true, local: local), isTrue);
    expect(GmHub.logoReachable(publik, home: true, local: local), isTrue);
  });

  test('ute gäller den publika adressen men inte hemnätets', () {
    expect(GmHub.logoReachable(publik, home: false, local: local), isTrue);
    expect(GmHub.logoReachable(hemma, home: false, local: local), isFalse);
  });

  test('bygge utan hemadress: allt gäller', () {
    expect(GmHub.logoReachable(publik, home: false, local: ''), isTrue);
  });
}
