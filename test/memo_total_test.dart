import 'package:financial_app/models/memo_total.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appends a total when there is none', () {
    expect(memoWithTotal('', 44.4), 'ΣΥΝΟΛΟ: 44,40');
    expect(memoWithTotal('ΕΥΔΑΠ ΒΕΡΓΗ', 44.4), 'ΕΥΔΑΠ ΒΕΡΓΗ - ΣΥΝΟΛΟ: 44,40');
  });

  test('replaces only the amount of an existing total, however written', () {
    expect(
      memoWithTotal('ΕΥΔΑΠ ΒΕΡΓΗ - Σύνολο: 43.03', 44.4),
      'ΕΥΔΑΠ ΒΕΡΓΗ - Σύνολο: 44.40',
    );
    expect(
      memoWithTotal('ΔΕΗ - ΣΥΝΟΛΟ: 150,00 (πάγιο)', 154),
      'ΔΕΗ - ΣΥΝΟΛΟ: 154,00 (πάγιο)',
    );
    expect(memoWithTotal('x σύνολο :12', 5), 'x σύνολο :5,00');
  });
}
