import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/main.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Synthetic data only.
Transaction tx(
  String memo, {
  String account = 'Πορτοφόλι',
  String payee = 'Ταβέρνα',
  int outflowCents = 0,
  int inflowCents = 0,
  String cleared = 'Uncleared',
  String? transferLinkId,
  DateTime? date,
}) => Transaction(
  account: account,
  flag: '',
  date: date ?? DateTime(2026, 9, 1),
  payee: payee,
  category: 'Τρόφιμα',
  categoryGroup: 'Καθημερινά',
  memo: memo,
  outflowCents: outflowCents,
  inflowCents: inflowCents,
  cleared: cleared,
  transferLinkId: transferLinkId,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;

  setUp(() async {
    await initializeDateFormatting('el_GR');
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });

  Future<void> pumpDesktop(WidgetTester tester, List<Transaction> data) async {
    tester.view.physicalSize = const Size(1900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => FinanceRepository(db).replaceAll(data));
    await tester.pumpWidget(FinancialApp(openDatabase: () => db));
    for (var i = 0; i < 50 && find.byType(DataTable).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  /// Waits for the queued database writes.
  Future<List<Transaction>> stored(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    return (await tester.runAsync(
      () => FinanceRepository(db).loadTransactions(),
    ))!;
  }

  /// A desktop test; the sidebar title overflows with the test font only.
  void desktopTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflowed')) return;
        original?.call(details);
      };
      try {
        await body(tester);
      } finally {
        FlutterError.onError = original;
      }
    });
  }

  /// Right click on [rowText], Duplicate, keep the date (today).
  Future<void> openDuplicate(WidgetTester tester, String rowText) async {
    await tester.tap(find.text(rowText).first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  Finder amountField() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  desktopTest('a duplicated transfer gets its own other side', (tester) async {
    final original = [
      tx(
        'ανάληψη',
        payee: 'Transfer: Τράπεζα',
        outflowCents: 5000,
        cleared: 'Cleared',
        transferLinkId: 'L1',
      ),
      tx(
        'ανάληψη',
        account: 'Τράπεζα',
        payee: 'Transfer: Πορτοφόλι',
        inflowCents: 5000,
        cleared: 'Cleared',
        transferLinkId: 'L1',
      ),
    ];
    await pumpDesktop(tester, original);
    await openDuplicate(tester, 'ανάληψη');

    final field = tester.widget<TextField>(amountField());
    expect(field.controller!.text, '50,00');
    await tester.enterText(amountField(), '1.234,56');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    final ids = original.map((item) => item.id).toSet();
    final copies = (await stored(
      tester,
    )).where((item) => !ids.contains(item.id)).toList();
    expect(copies, hasLength(2));
    // A plain transaction keeps its memo, without the total.
    expect(copies.every((item) => item.memo == 'ανάληψη'), isTrue);
    final link = copies.first.transferLinkId;
    expect(link, isNotNull);
    expect(link, isNot('L1'));
    expect(copies.every((item) => item.transferLinkId == link), isTrue);
    expect(copies.every((item) => item.cleared == 'Uncleared'), isTrue);
    expect(copies.map((item) => item.account).toSet(), {
      'Πορτοφόλι',
      'Τράπεζα',
    });
    expect(copies.map((item) => item.outflowCents + item.inflowCents).toSet(), {
      123456,
    });
    expect(copies.map((item) => item.netCents).reduce((a, b) => a + b), 0);
  });

  desktopTest('an invalid amount is refused with a message', (tester) async {
    await pumpDesktop(tester, [tx('καφές', outflowCents: 240)]);
    await openDuplicate(tester, 'καφές');

    await tester.enterText(amountField(), 'abc');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();
    expect(find.text('Μη έγκυρο ποσό.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Άκυρο'));
    await tester.pumpAndSettle();
    expect(await stored(tester), hasLength(1));
  });

  desktopTest('a split copy keeps directions and does not merge', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final original = [
      // Dated today, the duplicate's default date.
      tx('Split (1/2) δείπνο - ΣΥΝΟΛΟ: 50,00', outflowCents: 6000, date: today),
      tx('Split (2/2) δείπνο - ΣΥΝΟΛΟ: 50,00', inflowCents: 1000, date: today),
    ];
    await pumpDesktop(tester, original);
    await openDuplicate(tester, 'Split (Multiple Categories)...');

    // Outflow 60,00 less inflow 10,00.
    final field = tester.widget<TextField>(amountField());
    expect(field.controller!.text, '50,00');
    await tester.tap(find.text('Αντιγραφή'));
    await tester.pumpAndSettle();

    final ids = original.map((item) => item.id).toSet();
    final copies = (await stored(
      tester,
    )).where((item) => !ids.contains(item.id)).toList();
    expect(copies, hasLength(2));
    copies.sort((a, b) => b.outflowCents.compareTo(a.outflowCents));
    expect(copies[0].outflowCents, 6000);
    expect(copies[1].inflowCents, 1000);
    // Same date and memo as the original, yet a split of its own.
    // (The `Split (i/n)` prefix of the seed rows is dropped on load.)
    expect(copies[0].memo, 'δείπνο - ΣΥΝΟΛΟ: 50,00');
    expect(copies[1].memo, 'δείπνο - ΣΥΝΟΛΟ: 50,00');
    expect(copies[0].splitId, isNotNull);
    expect(copies[0].splitId, copies[1].splitId);
    expect(copies[0].splitId, isNot(original[0].splitId));
    expect(find.text('Split (Multiple Categories)...'), findsNWidgets(2));
  });
}
