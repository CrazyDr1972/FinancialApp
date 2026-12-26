import 'package:financial_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const payees = ['Άλφα Βήτα Market', 'Βήτα', 'Γάμμα Παπάς'];

  test('matches anywhere in the name, whatever the case and accents', () {
    expect(matchingPayees(payees, 'βητα'), ['Βήτα', 'Άλφα Βήτα Market']);
    expect(matchingPayees(payees, 'ARK'), ['Άλφα Βήτα Market']);
    expect(matchingPayees(payees, 'ΠΑΠΑΣ'), ['Γάμμα Παπάς']);
    expect(matchingPayees(payees, ''), payees);
    expect(matchingPayees(payees, 'δέλτα'), isEmpty);
  });
}
