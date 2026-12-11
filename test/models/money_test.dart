import 'package:financial_app/models/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('toCents', () {
    test('rounds away binary floating point noise', () {
      expect(toCents(0.1 + 0.2), 30);
      expect(toCents(19.99), 1999);
      expect(toCents(1234567.89), 123456789);
    });
  });

  group('parseYnabMoneyCents', () {
    test('parses euro amounts with thousands separators', () {
      expect(parseYnabMoneyCents('€1,234.56'), 123456);
      expect(parseYnabMoneyCents('€0.00'), 0);
      expect(parseYnabMoneyCents(' 12.3 '), 1230);
    });

    test('treats blank or garbage as zero', () {
      expect(parseYnabMoneyCents(''), 0);
      expect(parseYnabMoneyCents('abc'), 0);
    });
  });

  group('allocateCents', () {
    test('splits proportionally and always sums to the total', () {
      final result = allocateCents(1000, [100, 200, 700]);
      expect(result, [100, 200, 700]);

      final uneven = allocateCents(100, [1, 1, 1]);
      expect(uneven.reduce((a, b) => a + b), 100);
      expect(uneven, [33, 33, 34]);
    });

    test('scales a duplicate to a new total', () {
      expect(allocateCents(5000, [1000, 1500]), [2000, 3000]);
    });

    test('puts everything on the last part when weights are zero', () {
      expect(allocateCents(900, [0, 0, 0]), [0, 0, 900]);
    });

    test('returns nothing for no parts', () {
      expect(allocateCents(100, const []), isEmpty);
    });

    group('rescaleSignedCents', () {
      test('keeps each part\'s share and direction', () {
        // Outflow 60, inflow 10: net outflow 50, rescaled to 100.
        expect(rescaleSignedCents([6000, -1000], 10000), [12000, -2000]);
        // Net inflow stays inflow.
        expect(rescaleSignedCents([-3000, 1000], 4000), [-6000, 2000]);
      });

      test('always sums to the total', () {
        final result = rescaleSignedCents([100, 100, 100], 1000);
        expect(result.reduce((a, b) => a + b), 1000);
      });

      test('scales parts that cancel out by size', () {
        expect(rescaleSignedCents([1000, -1000], 3000), [1500, -1500]);
      });
    });
  });
}
