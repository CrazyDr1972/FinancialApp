import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/models/budget.dart';
import 'package:financial_app/models/targets.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only.
const cash = 'Τράπεζα';
const card = 'Bank VISA';
const food = 'Φαγητό: Σούπερ';
const payment = 'Credit Card Payments: $card';

Transaction row(DateTime date, int cents, {String account = cash}) =>
    Transaction(
      account: account,
      flag: '',
      date: date,
      payee: 'Κάποιος',
      category: 'Σούπερ',
      categoryGroup: 'Φαγητό',
      memo: '',
      outflowCents: cents < 0 ? -cents : 0,
      inflowCents: cents > 0 ? cents : 0,
      cleared: 'Cleared',
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final start = DateTime(2026, 1);

  BudgetSnapshot budget(
    List<Transaction> list,
    DateTime month, [
    Map<DateTime, Map<String, int>> assigned = const {},
  ]) => computeBudget(
    list,
    month: month,
    today: DateTime(2026, 12, 31),
    assigned: assigned,
    start: start,
  );

  TargetProgress progress(
    CategoryTarget target,
    DateTime month, [
    Map<DateTime, Map<String, int>> assigned = const {},
    List<Transaction> list = const [],
  ]) => targetProgress(
    target,
    food,
    month: month,
    snapshot: budget(list, month, assigned),
    assigned: assigned,
    start: start,
  )!;

  AutoAssignPlan plan(
    AutoAssign kind,
    List<Transaction> list,
    DateTime month, {
    Map<DateTime, Map<String, int>> assigned = const {},
    Map<String, CategoryTarget> targets = const {},
    List<String> labels = const [food],
  }) => autoAssign(
    kind,
    labels,
    month: month,
    snapshot: budget(list, month, assigned),
    recompute: (amounts) => budget(list, month, {
      ...assigned,
      month: {...?assigned[month], ...amounts},
    }),
    targets: targets,
    assigned: assigned,
    start: start,
  );

  test('a monthly refill counts what is left over, setting aside not', () {
    final assigned = {
      start: {food: 10000},
    };
    final february = DateTime(2026, 2);
    expect(
      progress(
        const CategoryTarget(amountCents: 30000),
        february,
        assigned,
      ).missing,
      20000,
    );
    expect(
      progress(
        const CategoryTarget(amountCents: 30000, refill: false),
        february,
        assigned,
      ).missing,
      30000,
    );
  });

  test('a yearly target is shared out over the months left', () {
    // 104 by November, 47.31 in already: 28.35 in October.
    final target = CategoryTarget(
      amountCents: 10400,
      cadence: TargetCadence.yearly,
      due: DateTime(2026, 11),
    );
    final october = progress(target, DateTime(2026, 10), {
      DateTime(2026, 3): {food: 4731},
    });
    expect(october.funded, 4731);
    expect(october.share, 2835);
    expect(october.missing, 2835);
    // The next December starts a new year of it.
    expect(target.dueFor(DateTime(2026, 12)), DateTime(2027, 11));
  });

  test('a target once stops asking after its month', () {
    final target = CategoryTarget(
      amountCents: 1000,
      cadence: TargetCadence.once,
      due: DateTime(2026, 3),
    );
    expect(progress(target, DateTime(2026, 2)).share, 500);
    expect(target.dueFor(DateTime(2026, 4)), isNull);
  });

  test('underfunded is the larger of the target and the overspending', () {
    final month = DateTime(2026, 3);
    final list = [row(DateTime(2026, 3, 2), -26800)];
    int need(int target) => plan(
      AutoAssign.underfunded,
      list,
      month,
      targets: {food: CategoryTarget(amountCents: target)},
    ).amounts[food]!;
    expect(need(30000), 30000);
    expect(need(10000), 26800);
  });

  test('covering a card purchase does not also pay the card twice', () {
    final month = DateTime(2026, 3);
    final list = [row(DateTime(2026, 3, 2), -5000, account: card)];
    final result = plan(
      AutoAssign.underfunded,
      list,
      month,
      labels: [food, payment],
    );
    expect(result.amounts, {food: 5000});
    expect(result.figure, 5000);
  });

  test('averages start at the first month with an amount', () {
    final list = [
      row(DateTime(2026, 2, 1), -1000),
      row(DateTime(2026, 4, 1), -2001),
    ];
    final may = DateTime(2026, 5);
    // February, March (nothing) and April; rounded half up.
    expect(plan(AutoAssign.averageSpent, list, may).figure, 1000);
    expect(plan(AutoAssign.spentLastMonth, list, may).figure, 2001);
    final assigned = {
      DateTime(2026, 3): {food: 500},
      DateTime(2026, 4): {food: 1000},
    };
    expect(
      plan(AutoAssign.averageAssigned, list, may, assigned: assigned).figure,
      750,
    );
    expect(
      plan(AutoAssign.assignedLastMonth, list, may, assigned: assigned).figure,
      1000,
    );
  });

  test('reset gives back what is left or what was assigned', () {
    final month = DateTime(2026, 3);
    final list = [row(DateTime(2026, 3, 2), -300)];
    final assigned = {
      month: {food: 1000},
    };
    final available = plan(
      AutoAssign.resetAvailable,
      list,
      month,
      assigned: assigned,
    );
    expect(available.figure, 700);
    expect(available.amounts, {food: 300});
    final all = plan(AutoAssign.resetAssigned, list, month, assigned: assigned);
    expect(all.figure, 1000);
    expect(all.amounts, {food: 0});
  });

  test('targets are stored, changed and removed', () async {
    final repository = FinanceRepository(AppDatabase(NativeDatabase.memory()));
    addTearDown(repository.close);
    await repository.saveTarget(food, const CategoryTarget(amountCents: 100));
    final yearly = CategoryTarget(
      amountCents: 200,
      cadence: TargetCadence.yearly,
      refill: false,
      due: DateTime(2027, 11),
    );
    await repository.saveTarget(food, yearly);
    expect(await repository.loadTargets(), {food: yearly});
    await repository.saveTarget(food, null);
    expect(await repository.loadTargets(), isEmpty);
  });
}
