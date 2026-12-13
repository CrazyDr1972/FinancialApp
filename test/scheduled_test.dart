import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/main.dart';
import 'package:financial_app/models/scheduled_transaction.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Synthetic data only.
Transaction tx(String account, int inflowCents) => Transaction(
  account: account,
  flag: '',
  date: DateTime(2026, 9, 1),
  payee: 'Αρχικό',
  category: 'Τρόφιμα',
  categoryGroup: 'Καθημερινά',
  memo: '',
  outflowCents: 0,
  inflowCents: inflowCents,
  cleared: 'Cleared',
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;

  setUp(() async {
    await initializeDateFormatting('el_GR');
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });

  testWidgets('entering a scheduled transfer creates both sides', (
    tester,
  ) async {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('overflowed')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
    tester.view.physicalSize = const Size(1900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final item = ScheduledTransaction(
      account: 'Πορτοφόλι',
      payee: 'Transfer : Τράπεζα',
      category: 'Category not needed',
      categoryGroup: '',
      memo: 'μηνιαία',
      outflowCents: 5000,
      inflowCents: 0,
      flag: '',
      frequency: Frequency.monthly,
      nextDate: DateTime(2026, 9, 5),
    );
    await tester.runAsync(() async {
      final repository = FinanceRepository(db);
      await repository.replaceAll([tx('Πορτοφόλι', 10000), tx('Τράπεζα', 1)]);
      await repository.saveScheduled(upserts: [item]);
    });
    await tester.pumpWidget(FinancialApp(openDatabase: () => db));
    for (var i = 0; i < 50 && find.byType(DataTable).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    await tester.tap(find.text('Προγραμματισμένες'));
    await tester.pumpAndSettle();
    expect(find.text('Προς καταχώρηση'), findsOneWidget);
    await tester.tap(find.byTooltip('Καταχώρηση συναλλαγής'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    final transactions = (await tester.runAsync(
      () => FinanceRepository(db).loadTransactions(),
    ))!;
    final created = transactions.where((t) => t.memo == 'μηνιαία').toList();
    expect(created, hasLength(2));
    final source = created.firstWhere((t) => t.account == 'Πορτοφόλι');
    final other = created.firstWhere((t) => t.account == 'Τράπεζα');
    expect(source.outflowCents, 5000);
    expect(other.inflowCents, 5000);
    expect(source.transferLinkId, isNotNull);
    expect(other.transferLinkId, source.transferLinkId);
    // Entered today, under the id of the date it was due.
    final now = DateTime.now();
    expect(source.date, DateTime(now.year, now.month, now.day));
    expect(other.date, source.date);
    expect(source.id, item.occurrenceId(DateTime(2026, 9, 5)));

    final scheduled = (await tester.runAsync(
      () => FinanceRepository(db).loadScheduled(),
    ))!;
    expect(scheduled.single.nextDate, DateTime(2026, 10, 5));
  });

  test('the extra frequencies follow YNAB', () {
    DateTime? next(Frequency f, DateTime d) => nextOccurrence(d, f, d.day);
    expect(next(Frequency.daily, DateTime(2026, 12, 31)), DateTime(2027, 1, 1));
    expect(
      next(Frequency.everyFourWeeks, DateTime(2026, 12, 12)),
      DateTime(2027, 1, 9),
    );
    expect(
      next(Frequency.everyFourMonths, DateTime(2026, 10, 31)),
      DateTime(2027, 2, 28),
    );
    expect(
      next(Frequency.twiceYearly, DateTime(2026, 12, 5)),
      DateTime(2027, 6, 5),
    );
    expect(
      next(Frequency.everyTwoYears, DateTime(2026, 12, 5)),
      DateTime(2028, 12, 5),
    );
    // Twice a month: the 11th and the 26th, then the 11th of the next month.
    expect(
      next(Frequency.twiceMonthly, DateTime(2026, 12, 11)),
      DateTime(2026, 12, 26),
    );
    expect(
      nextOccurrence(DateTime(2026, 12, 26), Frequency.twiceMonthly, 11),
      DateTime(2027, 1, 11),
    );
    expect(
      nextOccurrence(DateTime(2027, 1, 11), Frequency.twiceMonthly, 11),
      DateTime(2027, 1, 26),
    );
  });
}
