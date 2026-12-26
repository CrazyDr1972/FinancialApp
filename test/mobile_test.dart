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

// Synthetic data only.
Transaction tx(
  String payee, {
  String account = 'Πορτοφόλι',
  String memo = '',
  int outflowCents = 240,
}) => Transaction(
  account: account,
  flag: '',
  date: DateTime(2026, 9, 1),
  payee: payee,
  category: 'Τρόφιμα',
  categoryGroup: 'Καθημερινά',
  memo: memo,
  outflowCents: outflowCents,
  inflowCents: 0,
  cleared: 'Uncleared',
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;

  setUp(() async {
    await initializeDateFormatting('el_GR');
    db = AppDatabase(NativeDatabase.memory());
  });

  Future<void> pumpPhone(WidgetTester tester, List<Transaction> data) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => FinanceRepository(db).replaceAll(data));
    await tester.pumpWidget(FinancialApp(openDatabase: () => db));
    for (var i = 0; i < 50 && find.text('Working').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  /// Waits for the queued database writes.
  Future<List<Transaction>> stored(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    return (await tester.runAsync(
      () => FinanceRepository(db).loadTransactions(),
    ))!;
  }

  testWidgets('a phone shows a list, and edits are saved', (tester) async {
    await pumpPhone(tester, [tx('Φούρνος', memo: 'ψωμί')]);
    expect(find.text('Φούρνος'), findsOneWidget);
    expect(find.text('ψωμί'), findsOneWidget);
    expect(find.textContaining('2,40'), findsWidgets);

    await tester.tap(find.text('Φούρνος'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'ψωμί'), 'κουλούρι');
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();

    expect(find.text('κουλούρι'), findsOneWidget);
    expect((await stored(tester)).single.memo, 'κουλούρι');
  });

  testWidgets('the + button adds a transaction', (tester) async {
    await pumpPhone(tester, [tx('Φούρνος')]);
    await tester.tap(find.byTooltip('Νέα συναλλαγή'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Ποσό'), '12,50');
    await tester.enterText(
      find.widgetWithText(TextField, 'Δικαιούχος'),
      'Νέος',
    );
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();

    expect(find.text('Νέος'), findsOneWidget);
    final added = (await stored(tester)).firstWhere((t) => t.payee == 'Νέος');
    expect(added.outflowCents, 1250);
    expect(added.account, 'Πορτοφόλι');
  });

  testWidgets('a new transfer gets its counterpart', (tester) async {
    await pumpPhone(tester, [tx('Φούρνος'), tx('Μισθός', account: 'Τράπεζα')]);
    await tester.tap(find.byTooltip('Νέα συναλλαγή'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Ποσό'), '20');
    await tester.enterText(
      find.widgetWithText(TextField, 'Δικαιούχος'),
      'Transfer : Τράπεζα',
    );
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();

    final all = await stored(tester);
    final counterpart = all.singleWhere(
      (t) => t.account == 'Τράπεζα' && t.payee.startsWith('Transfer'),
    );
    expect(counterpart.inflowCents, 2000);
    expect(counterpart.payee, 'Transfer: Πορτοφόλι');
  });

  testWidgets('a long press duplicates a transaction', (tester) async {
    await pumpPhone(tester, [tx('Φούρνος', memo: 'ψωμί')]);
    await tester.longPress(find.text('Φούρνος'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '3,50');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Δημιουργήθηκε αντίγραφο'), findsOneWidget);
    final saved = await stored(tester);
    expect(saved, hasLength(2));
    expect(saved.map((item) => item.outflowCents).toSet(), {240, 350});
    expect(saved.every((item) => item.memo == 'ψωμί'), isTrue);
  });

  testWidgets('the editor and a split\'s sheet duplicate too', (tester) async {
    await pumpPhone(tester, [
      tx('Φούρνος', memo: 'ψωμί'),
      tx('Αγορά', memo: 'Split (1/2) ψώνια', outflowCents: 600),
      tx('Αγορά', memo: 'Split (2/2) ψώνια', outflowCents: 400),
    ]);

    // The editor's copy button.
    await tester.tap(find.text('Φούρνος'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Αντιγραφή'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    // The split's sheet.
    await tester.tap(find.text('Αγορά'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '20');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    final saved = await stored(tester);
    expect(saved, hasLength(6));
    final parts = saved.where((item) => item.memo.contains('ΣΥΝΟΛΟ: 20,00'));
    expect(parts.map((item) => item.outflowCents).toList()..sort(), [
      800,
      1200,
    ]);
  });

  testWidgets('a search that finds one split part shows and copies it all', (
    tester,
  ) async {
    final original = [
      tx('Leroy Merlin', memo: 'Split (1/2) εργαλεία', outflowCents: 3000),
      tx('Κατάστημα', memo: 'Split (2/2) εργαλεία', outflowCents: 2000),
      tx('Φούρνος', memo: 'ψωμί'),
    ];
    await pumpPhone(tester, original);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Αναζήτηση...',
      ),
      'leroy',
    );
    await tester.pumpAndSettle();
    expect(find.text('Φούρνος'), findsNothing);

    await tester.longPress(find.text('Leroy Merlin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // The whole split's total, not only the part that matched.
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, '50,00');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    final ids = original.map((item) => item.id).toSet();
    final copies = (await stored(
      tester,
    )).where((item) => !ids.contains(item.id)).toList();
    expect(copies.map((item) => item.outflowCents).toSet(), {3000, 2000});
  });

  testWidgets('future transactions sit in a collapsed tab', (tester) async {
    final future = DateTime.now().add(const Duration(days: 30));
    await pumpPhone(tester, [
      tx('Παρελθόν'),
      tx('Μέλλον').copyWith(date: DateUtils.dateOnly(future)),
    ]);
    expect(find.textContaining('Μελλοντικές συναλλαγές (1)'), findsOneWidget);
    expect(find.text('Μέλλον'), findsNothing);
    await tester.tap(find.textContaining('Μελλοντικές συναλλαγές'));
    await tester.pumpAndSettle();
    expect(find.text('Μέλλον'), findsOneWidget);
  });

  testWidgets('scheduled ones are listed, a pending one is entered', (
    tester,
  ) async {
    await tester.runAsync(
      () => FinanceRepository(db).saveScheduled(
        upserts: [
          ScheduledTransaction(
            account: 'Πορτοφόλι',
            payee: 'Πάγιο',
            category: 'Έξοδα',
            categoryGroup: 'Τράπεζες',
            memo: '',
            outflowCents: 80,
            inflowCents: 0,
            flag: '',
            frequency: Frequency.once,
            nextDate: DateTime(2020, 1, 1),
          ),
        ],
      ),
    );
    await pumpPhone(tester, [tx('Φούρνος')]);
    await tester.tap(
      find.textContaining('Μελλοντικές συναλλαγές (1) · 1 προς καταχώρηση'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Πάγιο'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    expect(
      (await stored(tester)).where((t) => t.payee == 'Πάγιο'),
      hasLength(1),
    );
    expect(find.textContaining('προς καταχώρηση'), findsNothing);
  });

  testWidgets('a split shows its master first and expands to its parts', (
    tester,
  ) async {
    await pumpPhone(tester, [
      tx('Αγορά', memo: 'Split (1/2) ψώνια', outflowCents: 600),
      tx('Αγορά', memo: 'Split (2/2) ψώνια', outflowCents: 400),
    ]);
    expect(find.textContaining('Split · 2'), findsOneWidget);
    expect(find.text('Τρόφιμα'), findsNothing);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.text('Τρόφιμα'), findsNWidgets(2));
  });

  List<Transaction> splitOf(DateTime date) => [
    tx(
      'Αγορά',
      memo: 'ψώνια',
      outflowCents: 600,
    ).copyWith(date: date, splitId: 's1'),
    tx(
      'Αγορά',
      memo: 'ψώνια',
      outflowCents: 400,
    ).copyWith(date: date, splitId: 's1'),
  ];

  testWidgets('a split is cleared whole from the list', (tester) async {
    await pumpPhone(tester, splitOf(DateTime(2026, 9, 1)));
    await tester.tap(find.byTooltip('Uncleared'));
    await tester.pumpAndSettle();
    expect((await stored(tester)).map((t) => t.cleared), [
      'Cleared',
      'Cleared',
    ]);
    await tester.tap(find.byTooltip('Cleared'));
    await tester.pumpAndSettle();
    expect((await stored(tester)).map((t) => t.cleared).toSet(), {'Uncleared'});
  });

  testWidgets('a split can be made repeating on the phone', (tester) async {
    await pumpPhone(tester, splitOf(DateTime(2026, 9, 1)));
    await tester.longPress(find.text('Αγορά'));
    await tester.pumpAndSettle();
    expect(find.text('Enter Now'), findsNothing);
    await tester.tap(find.text('Make Repeating…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();
    // The transaction stays.
    expect(await stored(tester), hasLength(2));
    final scheduled = (await tester.runAsync(
      FinanceRepository(db).loadScheduled,
    ))!;
    expect(scheduled, hasLength(2));
    expect(scheduled.map((s) => s.groupId).toSet(), hasLength(1));
  });

  testWidgets('a future split is entered now from its sheet', (tester) async {
    final today = DateUtils.dateOnly(DateTime.now());
    await pumpPhone(tester, [
      tx('Παρελθόν'),
      ...splitOf(today.add(const Duration(days: 30))),
    ]);
    await tester.tap(find.textContaining('Μελλοντικές συναλλαγές'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Αγορά'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    final entered = (await stored(tester)).where((t) => t.payee == 'Αγορά');
    expect(entered.map((t) => t.date), [today, today]);
  });

  testWidgets('a new category is added from the phone picker', (tester) async {
    await pumpPhone(tester, [tx('Φούρνος')]);
    await tester.tap(find.text('Φούρνος'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Καθημερινά: Τρόφιμα'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Νέα κατηγορία'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Όνομα κατηγορίας'),
      'Ψωμί',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Αποθήκευση'));
    await tester.pumpAndSettle();
    expect(find.text('Καθημερινά: Ψωμί'), findsOneWidget);
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();

    expect((await stored(tester)).single.category, 'Ψωμί');
  });
}
