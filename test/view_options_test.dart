import 'package:financial_app/models/transaction.dart';
import 'package:financial_app/models/view_options.dart';
import 'package:flutter_test/flutter_test.dart';

Transaction row(
  String id,
  DateTime date,
  int cents, {
  String cleared = 'Cleared',
  String? splitId,
}) => Transaction(
  id: id,
  account: 'A',
  flag: '',
  date: date,
  payee: id,
  category: '',
  categoryGroup: '',
  memo: '',
  outflowCents: cents < 0 ? -cents : 0,
  inflowCents: cents > 0 ? cents : 0,
  cleared: cleared,
  splitId: splitId,
);

void main() {
  final now = DateTime(2026, 2, 15);
  List<String> ids(ViewOptions view, List<Transaction> list) => [
    for (final item in view.apply(list, now)) item.id,
  ];

  test('periods cover whole months', () {
    final list = [
      row('nov', DateTime(2025, 11, 30), 1),
      row('dec', DateTime(2025, 12, 1), 1),
      row('jan', DateTime(2026, 1, 31), 1),
      row('feb', DateTime(2026, 2, 28), 1),
      row('mar', DateTime(2026, 3, 1), 1),
    ];
    List<String> of(DatePreset preset) =>
        ids(ViewOptions(preset: preset), list);
    expect(of(DatePreset.all), ['nov', 'dec', 'jan', 'feb', 'mar']);
    expect(of(DatePreset.thisMonth), ['feb']);
    expect(of(DatePreset.lastMonth), ['jan']);
    expect(of(DatePreset.latest3Months), ['dec', 'jan', 'feb']);
    expect(of(DatePreset.thisYear), ['jan', 'feb', 'mar']);
    expect(of(DatePreset.lastYear), ['nov', 'dec']);
    expect(
      ids(
        ViewOptions(
          preset: DatePreset.custom,
          from: DateTime(2025, 12),
          to: DateTime(2026, 1),
        ),
        list,
      ),
      ['dec', 'jan'],
    );
  });

  test('a split is hidden only when all of it is reconciled', () {
    final date = DateTime(2026, 2, 1);
    final list = [
      row('done', date, 1, cleared: 'Reconciled'),
      row('a', date, 1, cleared: 'Reconciled', splitId: 's'),
      row('b', date, 1, splitId: 's'),
    ];
    expect(ids(const ViewOptions(showReconciled: false), list), ['a', 'b']);
  });

  test('running balance counts from the end of the list within a date', () {
    final balances = runningBalances([
      row('newer', DateTime(2026, 1, 2), -30),
      row('a', DateTime(2026, 1, 2), -5, splitId: 's'),
      row('b', DateTime(2026, 1, 2), -5, splitId: 's'),
      row('start', DateTime(2026, 1, 1), 100),
    ]);
    expect(balances, {'start': 100, 'a': 90, 'b': 90, 'newer': 60});
  });

  test('options survive being stored', () {
    final view = ViewOptions(
      preset: DatePreset.custom,
      from: DateTime(2025, 3),
      to: DateTime(2025, 5),
      showReconciled: false,
      showBalance: true,
      showMemo: false,
    );
    expect(ViewOptions.fromJson(view.toJson()).toJson(), view.toJson());
    expect(ViewOptions.fromJson(const {}).preset, DatePreset.all);
  });
}
