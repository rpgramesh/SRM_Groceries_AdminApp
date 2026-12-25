import 'package:flutter_test/flutter_test.dart';
import 'package:kisaan_foods_admin/models.dart';

void main() {
  group('extractBarcodeCandidatesFromText', () {
    test('reads the KF number printed under shelf-label bars', () {
      expect(
        extractBarcodeCandidatesFromText(
          'Tata Sampann Toor Dal 1 kg\n2008990209005\nKF 2008990209005',
        ),
        <String>['2008990209005'],
      );
    });

    test('reads a GS1 carton code before a retail code', () {
      expect(
        extractBarcodeCandidatesFromText(
          'Retail 9313820016504 Carton (01)19313715600303',
        ),
        <String>['19313715600303', '9313820016504'],
      );
    });

    test('repairs common OCR digit confusions in a KF number', () {
      expect(
        extractBarcodeCandidatesFromText('KF 2OO899O2O9OO5'),
        <String>['2008990209005'],
      );
    });

    test('ignores prices, weights and invalid check digits', () {
      expect(
        extractBarcodeCandidatesFromText(
          r'$5.49 per kg, 1 kg, phone 0468 431 127, code 2008990209006',
        ),
        isEmpty,
      );
    });

    test('finds a valid barcode joined to nearby OCR digits', () {
      expect(
        extractBarcodeCandidatesFromText('12008990209005'),
        contains('2008990209005'),
      );
    });
  });

  group('isValidGtin', () {
    test('accepts EAN-13 and GTIN-14, rejects a changed digit', () {
      expect(isValidGtin('2008990209005'), isTrue);
      expect(isValidGtin('19313715600303'), isTrue);
      expect(isValidGtin('2008990209006'), isFalse);
    });
  });
}
