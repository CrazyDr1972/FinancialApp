import 'package:financial_app/models/budget.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

const cash = 'Τράπεζα';
const card = 'Bank VISA';
const food = 'Φαγητό: Σούπερ';
const payment = 'Credit Card Payments: $card';

Transaction row(
  DateTime date,
  int cents, {
  String account = cash,
  String category = 'Σούπερ',
  String group = 'Φαγητό',
  String payee = 'Κάποιος',
}) => Transaction(
  account: account,
  flag: '',
  date: date,
  payee: payee,
  category: category,
  categoryGroup: category.isEmpty ? '' : group,
  memo: '',
  outflowCents: cents < 0 ? -cents : 0,
  inflowCents: cents > 0 ? cents : 0,
  cleared: 'Cleared',
);

Transaction income(DateTime date, int cents) =>
    row(date, cents, category: 'Ready to Assign', group: 'Inflow');

/// A transfer between two budget accounts (no category on either side).
List<Transaction> payCard(DateTime date, int cents) => [
  row(date, -cents, category: '', payee: 'Transfer : $card'),
  row(date, cents, account: card, category: '', payee: 'Transfer : $cash'),
];

void main() {
  final start = DateTime(2026, 1);
  final january = DateTime(2026, 1, 10);
  final february = DateTime(2026, 2, 10);

  BudgetSnapshot budget(
    List<Transaction> list,
    DateTime month, {
    Map<DateTime, Map<String, int>> assigned = const {},
  }) => computeBudget(
    list,
    month: month,
    today: DateTime(2026, 6, 1),
    assigned: assigned,
    start: start,
  );

  test('lists the transactions behind each category', () {
    final list = [
      row(january, -3000),
      row(january.add(const Duration(days: 1)), -2000, account: card),
      ...payCard(january, 1500),
      row(february, -100),
    ];
    final entries = budgetTransactions(
      list,
      month: start,
      today: DateTime(2026, 6, 1),
    );
    expect(entries[food]!.map((t) => t.netCents), [-2000, -3000]);
    // The purchase adds to the payment category, the payment takes away.
    expect(entries[payment]!.map((t) => -t.netCents), [2000, -1500]);
  });

  test('starts with the cash there is, not the card debt', () {
    final list = [
      income(DateTime(2025, 12, 1), 100000),
      row(DateTime(2025, 12, 2), -3000, account: card),
    ];
    final result = budget(list, start);
    expect(result.readyToAssign, 100000);
    expect(result.cards, {card});
    expect(result.categories[food]?.available ?? 0, 0);
  });

  test('what is left carries over', () {
    final list = [income(january, 50000), row(january, -3000)];
    final assigned = {
      start: {food: 10000},
    };
    final first = budget(list, january, assigned: assigned);
    expect(first.categories[food]!.available, 7000);
    expect(first.readyToAssign, 40000);
    final second = budget(list, february, assigned: assigned);
    expect(second.categories[food]!.available, 7000);
    expect(second.categories[food]!.activity, 0);
  });

  test('cash overspending comes out of next month, not the category', () {
    final list = [income(january, 50000), row(january, -3000)];
    final first = budget(list, january);
    expect(first.categories[food]!.available, -3000);
    expect(first.categories[food]!.cashOverspent, 3000);
    expect(first.readyToAssign, 50000);
    final second = budget(list, february);
    expect(second.categories[food]?.available ?? 0, 0);
    expect(second.readyToAssign, 47000);
  });

  test('card spending moves the money to the card payment', () {
    final list = [
      income(january, 50000),
      row(january, -3000, account: card),
      ...payCard(february, 2000),
    ];
    final assigned = {
      start: {food: 10000},
    };
    final first = budget(list, january, assigned: assigned);
    expect(first.categories[food]!.available, 7000);
    expect(first.categories[payment]!.available, 3000);
    final second = budget(list, february, assigned: assigned);
    expect(second.categories[payment]!.activity, -2000);
    expect(second.categories[payment]!.available, 1000);
    expect(second.readyToAssign, 40000);
  });

  test('uncovered card spending stays as debt', () {
    final list = [income(january, 50000), row(january, -3000, account: card)];
    final assigned = {
      start: {food: 1000},
    };
    final first = budget(list, january, assigned: assigned);
    expect(first.categories[food]!.available, -2000);
    expect(first.categories[food]!.cashOverspent, 0);
    expect(first.categories[payment]!.available, 1000);
    expect(budget(list, february, assigned: assigned).readyToAssign, 49000);
  });

  test('a card refund goes back from the card payment', () {
    final list = [
      row(january, -3000, account: card),
      row(january, 1000, account: card),
    ];
    final result = budget(
      list,
      january,
      assigned: {
        start: {food: 10000},
      },
    );
    expect(result.categories[food]!.available, 8000);
    expect(result.categories[payment]!.available, 2000);
  });

  test('tracking accounts and future rows are left out', () {
    final list = [
      income(january, 50000),
      row(january, -700, account: 'Δανεικά', category: ''),
      row(DateTime(2026, 7, 1), -100),
    ];
    final result = budget(list, january);
    expect(result.readyToAssign, 50000);
    expect(result.uncategorized, 0);
  });

  test('money assigned for later months is not free now', () {
    final result = budget(
      [income(january, 50000)],
      january,
      assigned: {
        DateTime(2026, 3): {food: 10000},
        DateTime(2025, 12): {food: 999},
      },
    );
    expect(result.readyToAssign, 40000);
  });

  test('typed amounts', () {
    expect(parseAssignment('', 500), 0);
    expect(parseAssignment('120', 500), 12000);
    expect(parseAssignment('1.000', 0), 100000);
    expect(parseAssignment('1.234,50 €', 0), 123450);
    expect(parseAssignment('12.5', 0), 1250);
    expect(parseAssignment('+20', 500), 2500);
    expect(parseAssignment('100+20-5', 500), 11500);
    expect(parseAssignment('-20', 500), -2000);
    expect(parseAssignment('abc', 500), isNull);
  });

  test('a loan account stays outside, whatever its transfers are called', () {
    final result = budget([
      income(january, 50000),
      row(january, -4000000, account: 'Δανεικά', category: ''),
      row(
        january,
        2000,
        account: 'Δανεικά',
        category: noCategoryName,
        group: '',
        payee: 'Transfer: $cash',
      ),
      row(january, -2000, payee: 'Transfer : Δανεικά'),
    ], january);
    expect(result.readyToAssign, 50000);
    expect(result.categories.keys, [food]);
  });

  test('a month before the start shows only its activity', () {
    final result = budget([
      row(DateTime(2025, 11, 3), -1500),
    ], DateTime(2025, 11));
    expect(result.budgeted, isFalse);
    expect(result.categories[food]!.activity, -1500);
  });
}
