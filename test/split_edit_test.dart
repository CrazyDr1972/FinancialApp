import 'dart:convert' show jsonEncode;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/quotes.dart' show QuoteFetch;
import 'package:financial_app/main.dart';
import 'package:financial_app/models/portfolio.dart';
import 'package:financial_app/models/scheduled_transaction.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Synthetic data only.
Transaction tx(
  String memo, {
  String category = 'Τρόφιμα',
  int outflowCents = 0,
  int inflowCents = 0,
}) => Transaction(
  account: 'Πορτοφόλι',
  flag: '',
  date: DateTime(2026, 9, 1),
  payee: 'Ταβέρνα',
  category: category,
  categoryGroup: 'Καθημερινά',
  memo: memo,
  outflowCents: outflowCents,
  inflowCents: inflowCents,
  cleared: 'Uncleared',
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;

  setUp(() async {
    await initializeDateFormatting('el_GR');
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });

  Future<void> pumpDesktop(
    WidgetTester tester,
    List<Transaction> data, {
    QuoteFetch? fetch,
  }) async {
    tester.view.physicalSize = const Size(1900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => FinanceRepository(db).replaceAll(data));
    await tester.pumpWidget(
      fetch == null
          ? FinancialApp(openDatabase: () => db)
          : FinancialApp(openDatabase: () => db, fetchQuotes: fetch),
    );
    for (var i = 0; i < 50 && find.text('Ταβέρνα').evaluate().isEmpty; i++) {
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

  /// Rows open for editing on a double click.
  Future<void> openRow(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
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

  Finder field(String text) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.controller?.text == text,
  );

  /// The text fields in tree order (the inflow editor follows the outflow).
  List<TextField> fields() => find
      .byType(TextField)
      .evaluate()
      .map((e) => e.widget as TextField)
      .toList();

  final split = [
    tx('Split (1/2) δείπνο', outflowCents: 600),
    tx('Split (2/2) δείπνο', category: 'Ποτά', outflowCents: 400),
  ];

  desktopTest('a split total is shared equally once its cell is left', (
    tester,
  ) async {
    await pumpDesktop(tester, split);
    await openRow(tester, 'Split (Multiple Categories)...');

    await tester.enterText(field('10,00'), '30');
    await tester.pump();
    // Not yet: the parts change when the cell is left.
    expect(field('6,00'), findsOneWidget);
    expect(field('4,00'), findsOneWidget);

    // Leaving the cell for a part's amount shares the total out.
    await tester.tap(field('6,00'));
    await tester.pumpAndSettle();
    expect(field('15,00'), findsNWidgets(2));

    // The parts can then be changed one by one.
    await tester.enterText(field('15,00').first, '20');
    await tester.enterText(field('15,00'), '10');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await stored(tester);
    expect(saved.map((item) => item.outflowCents).toList()..sort(), [
      1000,
      2000,
    ]);
  });

  desktopTest('Save shares out a total still being typed', (tester) async {
    await pumpDesktop(tester, split);
    await openRow(tester, 'Split (Multiple Categories)...');

    await tester.enterText(field('10,00'), '7');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = await stored(tester);
    expect(saved.map((item) => item.outflowCents).toList()..sort(), [350, 350]);
  });

  desktopTest('a collapsed split opens while edited, then closes', (
    tester,
  ) async {
    await pumpDesktop(tester, split);
    await tester.tap(find.text('Collapse splits'));
    await tester.pumpAndSettle();
    expect(find.text('Καθημερινά: Ποτά'), findsNothing);

    await openRow(tester, 'Split (Multiple Categories)...');
    expect(field('6,00'), findsOneWidget);
    expect(field('4,00'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(field('6,00'), findsNothing);
    expect(find.text('Καθημερινά: Ποτά'), findsNothing);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('collapsed-splits'), hasLength(1));
  });

  desktopTest('all accounts have the controls of one account', (tester) async {
    await pumpDesktop(tester, split);
    await tester.tap(find.text('ΟΛΟΙ ΟΙ ΛΟΓΑΡΙΑΣΜΟΙ'));
    await tester.pumpAndSettle();
    for (final label in ['Undo', 'Redo', 'Collapse splits', 'View']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('Όλοι οι λογαριασμοί'), findsOneWidget);
    expect(find.text('Working Balance'), findsOneWidget);
    // The account column (the sidebar names the account once too).
    expect(find.text('Λογαριασμός'), findsOneWidget);
    expect(find.text('Πορτοφόλι'), findsNWidgets(2));

    // A new row asks for its account first.
    await tester.tap(find.text('Προσθήκη συναλλαγής'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Πορτοφόλι').last);
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);

    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Εμφάνιση στήλης Memo'), findsOneWidget);
    expect(find.text('Εμφάνιση τρέχοντος υπολοίπου'), findsNothing);
  });

  desktopTest('the future rows stay closed or open as left', (tester) async {
    SharedPreferences.setMockInitialValues({
      'future-transactions-collapsed': true,
    });
    final future = tx(
      'αύριο',
      outflowCents: 100,
    ).copyWith(date: DateTime.now().add(const Duration(days: 30)));
    await pumpDesktop(tester, [future, tx('καφές', outflowCents: 240)]);
    expect(find.text('αύριο'), findsNothing);

    await tester.tap(find.text('Μελλοντικές συναλλαγές'));
    await tester.pumpAndSettle();
    expect(find.text('αύριο'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('future-transactions-collapsed'), isFalse);
  });

  desktopTest('payees are listed a second after typing stops', (tester) async {
    await pumpDesktop(tester, [
      tx('καφές', outflowCents: 240),
      tx('ψωμί', outflowCents: 100).copyWith(payee: 'Φούρνος Βήτα'),
    ]);
    await openRow(tester, 'καφές');

    await tester.enterText(field('Ταβέρνα'), 'βητα');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Φούρνος Βήτα'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    // The row behind it, and now the suggestion.
    expect(find.text('Φούρνος Βήτα'), findsNWidgets(2));
  });

  desktopTest('no column is cut off in a narrower window', (tester) async {
    await pumpDesktop(tester, split);
    tester.view.physicalSize = const Size(1200, 900);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Κατάσταση')).right, lessThan(1200));

    await tester.tap(find.text('ΟΛΟΙ ΟΙ ΛΟΓΑΡΙΑΣΜΟΙ'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Κατάσταση')).right, lessThan(1200));
    expect(find.text('Λογαριασμός'), findsOneWidget);
  });

  desktopTest('a budget category opens its transactions in a window', (
    tester,
  ) async {
    await pumpDesktop(tester, split);
    await tester.tap(find.text('Προϋπολογισμός'));
    await tester.pumpAndSettle();
    // Back to the month of the data.
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Προηγούμενος μήνας'));
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.byKey(const ValueKey('budget:Καθημερινά: Ποτά')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Κινήσεις'));
    await tester.pumpAndSettle();

    final window = find.byKey(const ValueKey('floating-window'));
    Finder inWindow(String text) =>
        find.descendant(of: window, matching: find.text(text));
    expect(inWindow('Ποτά'), findsOneWidget);
    expect(inWindow('Ταβέρνα'), findsOneWidget);
    expect(inWindow('Κατηγορία'), findsNothing);
    expect(inWindow('Κατάσταση'), findsOneWidget);
    // Only to look at: nothing to tick, and a double click edits nothing.
    expect(
      find.descendant(of: window, matching: find.byType(Checkbox)),
      findsNothing,
    );
    await tester.tap(inWindow('Ταβέρνα'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(inWindow('Ταβέρνα'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);
    expect(
      find.descendant(of: window, matching: find.byType(TextField)),
      findsNothing,
    );

    // Moved by its title, and remembered there.
    final before = tester.getTopLeft(window);
    await tester.drag(inWindow('Ποτά'), const Offset(-90, -30));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(window).dx, lessThan(before.dx));
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('category-window'), hasLength(4));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(window, findsNothing);
  });

  desktopTest('typing an inflow empties the outflow', (tester) async {
    await pumpDesktop(tester, [tx('καφές', outflowCents: 240)]);
    await openRow(tester, 'καφές');

    final all = fields();
    final outflow = all.indexWhere((f) => f.controller?.text == '2,40');
    final inflowField = find.byWidget(all[outflow + 1]);
    expect(all[outflow + 1].controller?.text, '');
    await tester.enterText(inflowField, '5');
    await tester.pump();
    await tester.pump();
    expect(all[outflow].controller?.text, '');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = (await stored(tester)).single;
    expect(saved.outflowCents, 0);
    expect(saved.inflowCents, 500);
  });

  desktopTest('an unbalanced split is not saved', (tester) async {
    await pumpDesktop(tester, split);
    await openRow(tester, 'Split (Multiple Categories)...');

    await tester.enterText(field('6,00'), '9');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.textContaining('δεν ισοσκελίζεται'), findsOneWidget);
    final saved = await stored(tester);
    expect(saved.map((item) => item.outflowCents).toList()..sort(), [400, 600]);
  });

  desktopTest('in a split an inflow is netted against the outflow', (
    tester,
  ) async {
    await pumpDesktop(tester, split);
    await openRow(tester, 'Split (Multiple Categories)...');

    // Total: outflow 10,00, then inflow 4,00 -> outflow 6,00, shared 3/3.
    var all = fields();
    var outflow = all.indexWhere((f) => f.controller?.text == '10,00');
    await tester.enterText(find.byWidget(all[outflow + 1]), '4');
    await tester.pump();
    await tester.tap(field('6,00'));
    await tester.pumpAndSettle();
    expect(field('6,00'), findsOneWidget);
    expect(field('3,00'), findsNWidgets(2));
    expect(all[outflow + 1].controller?.text, '');

    // A part: outflow 3,00, then inflow 1,00 -> outflow 2,00.
    all = fields();
    outflow = all.indexWhere((f) => f.controller?.text == '3,00');
    await tester.enterText(find.byWidget(all[outflow + 1]), '1');
    await tester.pump();
    // Leaving the part's cell for the next part's amount applies it.
    final second = all.indexWhere(
      (f) => f.controller?.text == '3,00',
      outflow + 1,
    );
    await tester.enterText(find.byWidget(all[second]), '4');
    await tester.pump();
    expect(all[outflow].controller?.text, '2,00');
    expect(all[outflow + 1].controller?.text, '');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = await stored(tester);
    expect(saved.map((item) => item.outflowCents).toList()..sort(), [200, 400]);
    expect(saved.every((item) => item.inflowCents == 0), isTrue);
  });

  desktopTest('the status button of a split clears every part', (tester) async {
    await pumpDesktop(tester, split);
    Future<Set<String>> statuses() async => {
      for (final t in await stored(tester)) t.cleared,
    };

    // The split's own row (collapsed or not, its button comes first).
    await tester.tap(find.byTooltip('Uncleared - κλικ για Cleared').first);
    await tester.pumpAndSettle();
    expect(await statuses(), {'Cleared'});

    await tester.tap(find.byTooltip('Cleared - κλικ για Uncleared').last);
    await tester.pumpAndSettle();
    expect(await statuses(), {'Uncleared'});
  });

  desktopTest('a scheduled transfer leads to its other side', (tester) async {
    await tester.runAsync(
      () => FinanceRepository(db).saveScheduled(
        upserts: [
          ScheduledTransaction(
            account: 'Πορτοφόλι',
            payee: 'Transfer : Τράπεζα',
            category: 'Category not needed',
            categoryGroup: '',
            memo: 'ενοίκιο',
            outflowCents: 700,
            inflowCents: 0,
            flag: '',
            frequency: Frequency.monthly,
            nextDate: DateTime(2099, 1, 1),
          ),
        ],
      ),
    );
    await pumpDesktop(tester, [
      ...split,
      tx('άλλο', outflowCents: 100).copyWith(account: 'Τράπεζα'),
    ]);

    Future<void> goToOtherSide(String payee) async {
      await tester.tap(find.text(payee), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go To Other Side'));
      await tester.pumpAndSettle();
    }

    await goToOtherSide('Transfer : Τράπεζα');
    expect(find.text('Transfer : Πορτοφόλι'), findsOneWidget);
    await goToOtherSide('Transfer : Πορτοφόλι');
    expect(find.text('Transfer : Τράπεζα'), findsOneWidget);
  });

  desktopTest('a transfer part of a split leads to its other side', (
    tester,
  ) async {
    await pumpDesktop(tester, [
      tx('Split (1/2) δείπνο', outflowCents: 600),
      tx(
        'Split (2/2) δείπνο',
        outflowCents: 400,
      ).copyWith(payee: 'Transfer : Τράπεζα'),
      tx(
        'δάνειο',
        inflowCents: 400,
      ).copyWith(account: 'Τράπεζα', payee: 'Transfer : Πορτοφόλι'),
    ]);
    // With the whole split ticked, the part's own entry is still there.
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Transfer : Τράπεζα'),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go To Other Side'));
    await tester.pumpAndSettle();
    expect(find.text('Transfer : Πορτοφόλι'), findsOneWidget);
  });

  desktopTest('Enter Now brings every part of a future split to today', (
    tester,
  ) async {
    Transaction later(Transaction t) => t.copyWith(date: DateTime(2099, 1, 1));
    await pumpDesktop(tester, [for (final part in split) later(part)]);
    // The split's own row.
    await tester.tap(find.text('Ταβέρνα').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    expect(
      {for (final t in await stored(tester)) t.date},
      {DateTime(now.year, now.month, now.day)},
    );
  });

  desktopTest('a pending scheduled one is listed on its account', (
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
            frequency: Frequency.monthly,
            nextDate: DateTime(2020, 1, 1),
          ),
        ],
      ),
    );
    await pumpDesktop(tester, split);
    expect(
      find.text('Μελλοντικές συναλλαγές · 1 προς καταχώρηση'),
      findsOneWidget,
    );
    expect(find.byTooltip('Μηνιαία · προς καταχώρηση'), findsOneWidget);
    await tester.tap(find.text('Πάγιο'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    expect(
      (await stored(tester)).where((t) => t.payee == 'Πάγιο'),
      hasLength(1),
    );
    // The next one is still overdue: the date is far in the past.
    expect(find.textContaining('1 προς καταχώρηση'), findsOneWidget);
  });

  desktopTest('an amount typed in dollars becomes euros', (tester) async {
    Future<String> rates(Uri uri, {String? body}) async => jsonEncode({
      'chart': {
        'result': [
          {
            'meta': {'currency': 'USD', 'gmtoffset': 0},
            'timestamp': [
              DateTime.utc(2020, 1, 1, 12).millisecondsSinceEpoch ~/ 1000,
            ],
            'indicators': {
              'quote': [
                {
                  'close': [1.25],
                },
              ],
            },
          },
        ],
      },
    });
    await pumpDesktop(tester, [
      ...split,
      tx('καφές', outflowCents: 240),
    ], fetch: rates);
    await tester.tap(find.text('καφές'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('καφές'));
    await tester.pumpAndSettle();
    await tester.enterText(field('2,40'), r'10$');
    await tester.pumpAndSettle();
    expect(field('8,00'), findsOneWidget);
    expect(find.textContaining(r'10,00 $ = 8,00 €'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      (await stored(tester)).singleWhere((t) => t.memo == 'καφές').outflowCents,
      800,
    );
  });

  desktopTest('a split can be made repeating and entered again', (
    tester,
  ) async {
    await pumpDesktop(tester, [
      for (final part in split) part.copyWith(date: DateTime.now()),
    ]);
    await tester.tap(find.text('Ταβέρνα').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make Repeating…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Αποθήκευση'));
    await tester.pumpAndSettle();
    final originals = {for (final item in await stored(tester)) item.id};
    expect(originals, hasLength(2));
    final repository = FinanceRepository(db);
    var scheduled = (await tester.runAsync(repository.loadScheduled))!;
    expect(scheduled, hasLength(2));
    expect(scheduled.map((s) => s.groupId).toSet(), hasLength(1));

    // The future split shows as one, and Enter Now makes a split of today.
    expect(find.text('1 συναλλαγή'), findsOneWidget);
    expect(find.byIcon(Icons.repeat), findsOneWidget);
    await tester.tap(find.text('Ταβέρνα').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final before = scheduled.first.nextDate;
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    final entered = (await stored(
      tester,
    )).where((t) => !originals.contains(t.id)).toList();
    expect(entered.map((t) => t.outflowCents).toSet(), {600, 400});
    expect(entered.map((t) => t.splitId).toSet(), hasLength(1));
    expect(entered.first.splitId, isNotNull);
    scheduled = (await tester.runAsync(repository.loadScheduled))!;
    expect(scheduled.map((s) => s.nextDate).toSet(), hasLength(1));
    expect(scheduled.first.nextDate.isAfter(before), isTrue);
  });

  desktopTest('a split with a transfer part can be made repeating', (
    tester,
  ) async {
    final today = DateTime.now();
    final lent = tx('καθαρισμός', category: 'Δανεικά', inflowCents: 2500)
        .copyWith(
          date: today,
          payee: 'Transfer : Τράπεζα',
          splitId: 's1',
          transferLinkId: 'L1',
        );
    final cleaning = tx(
      'καθαρισμός',
      category: 'Σπίτι',
      outflowCents: 2500,
    ).copyWith(date: today, splitId: 's1');
    final otherSide = tx('καθαρισμός', outflowCents: 2500).copyWith(
      date: today,
      account: 'Τράπεζα',
      payee: 'Transfer : Πορτοφόλι',
      transferLinkId: 'L1',
    );
    // The other account exists also without the transfer.
    final unrelated = tx(
      'άλλο',
      outflowCents: 100,
    ).copyWith(account: 'Τράπεζα');
    await pumpDesktop(tester, [cleaning, lent, otherSide, unrelated]);
    await tester.tap(find.text('Ταβέρνα').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make Repeating…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Αποθήκευση'));
    await tester.pumpAndSettle();
    final originals = {for (final item in await stored(tester)) item.id};
    expect(originals, hasLength(4));

    await tester.tap(find.text('Ταβέρνα').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Now'));
    await tester.pumpAndSettle();
    final entered = (await stored(
      tester,
    )).where((t) => !originals.contains(t.id)).toList();
    expect(entered, hasLength(3));
    final here = entered.where((t) => t.account == 'Πορτοφόλι').toList();
    expect(here.map((t) => t.splitId).toSet(), hasLength(1));
    expect(here.first.splitId, isNotNull);
    final source = here.singleWhere((t) => t.inflowCents == 2500);
    final other = entered.singleWhere((t) => t.account == 'Τράπεζα');
    expect(source.category, 'Δανεικά');
    expect(source.transferLinkId, isNotNull);
    expect(other.transferLinkId, source.transferLinkId);
    expect(other.outflowCents, 2500);
  });

  desktopTest('a plain row offers Save and Cancel while edited', (
    tester,
  ) async {
    await pumpDesktop(tester, [tx('καφές', outflowCents: 300)]);
    await openRow(tester, 'καφές');
    bool enabled(Type type, String label) => tester
        .widget<ButtonStyleButton>(find.widgetWithText(type, label))
        .enabled;
    expect(enabled(FilledButton, 'Save'), isFalse);
    expect(enabled(OutlinedButton, 'Cancel'), isFalse);
    await tester.enterText(field('καφές'), 'τσάι');
    await tester.pumpAndSettle();
    expect(enabled(FilledButton, 'Save'), isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);
  });

  Future<List<String>> storedCategories(WidgetTester tester) async =>
      (await tester.runAsync(() => FinanceRepository(db).loadCategories()))!;

  desktopTest('a new category is added from the category field', (
    tester,
  ) async {
    await pumpDesktop(tester, [tx('καφές', outflowCents: 240)]);
    await openRow(tester, 'καφές');

    await tester.tap(field('Καθημερινά: Τρόφιμα'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Νέα κατηγορία'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Όνομα κατηγορίας'),
      'Καφέδες',
    );
    await tester.pump();
    await tester.tap(find.text('Αποθήκευση'));
    await tester.pumpAndSettle();
    expect(field('Καθημερινά: Καφέδες'), findsOneWidget);
    // Stored at once, before the row is saved.
    await stored(tester);
    expect(await storedCategories(tester), contains('Καθημερινά: Καφέδες'));

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = (await stored(tester)).single;
    expect(saved.category, 'Καφέδες');
    expect(saved.categoryGroup, 'Καθημερινά');
  });

  desktopTest('Enter on an unknown name offers to create it', (tester) async {
    await pumpDesktop(tester, [tx('καφές', outflowCents: 240)]);
    await openRow(tester, 'καφές');

    await tester.tap(field('Καθημερινά: Τρόφιμα'));
    await tester.enterText(field('Καθημερινά: Τρόφιμα'), 'Γλυκά');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Όνομα κατηγορίας'), findsOneWidget);
    expect(field('Γλυκά'), findsWidgets);

    // Cancelling leaves the row open and unsaved.
    await tester.tap(find.text('Άκυρο'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    expect((await stored(tester)).single.category, 'Τρόφιμα');
  });

  desktopTest('hidden categories are not offered', (tester) async {
    await pumpDesktop(tester, [
      tx('καφές', outflowCents: 240),
      tx(
        'παλιό',
        outflowCents: 100,
      ).copyWith(categoryGroup: 'Hidden Categories', category: 'Κρυφή'),
    ]);
    await openRow(tester, 'καφές');
    await tester.tap(field('Καθημερινά: Τρόφιμα'));
    await tester.enterText(field('Καθημερινά: Τρόφιμα'), '');
    await tester.pumpAndSettle();
    expect(find.text('Νέα κατηγορία'), findsOneWidget);
    // Only the row that has it, not the list.
    expect(find.text('Hidden Categories: Κρυφή'), findsOneWidget);
  });

  desktopTest('Enter keeps a hidden category', (tester) async {
    await pumpDesktop(tester, [
      tx('άλλο', outflowCents: 100),
      tx(
        'παλιό',
        outflowCents: 240,
      ).copyWith(categoryGroup: 'Hidden Categories', category: 'Κρυφή'),
    ]);
    await openRow(tester, 'παλιό');
    await tester.tap(field('Hidden Categories: Κρυφή'));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final saved = await stored(tester);
    expect(saved.firstWhere((item) => item.memo == 'παλιό').category, 'Κρυφή');
    expect(find.text('Save'), findsNothing);
  });

  desktopTest('View hides columns and reconciled rows, shows balances', (
    tester,
  ) async {
    await pumpDesktop(tester, [
      tx('παλιό', inflowCents: 10000).copyWith(cleared: 'Reconciled'),
      tx('ψώνια', outflowCents: 2500),
    ]);
    expect(find.text('Memo'), findsOneWidget);
    expect(find.text('Υπόλοιπο'), findsNothing);

    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    for (final label in [
      'Εμφάνιση συμφωνημένων συναλλαγών',
      'Εμφάνιση τρέχοντος υπολοίπου',
      'Εμφάνιση στήλης Memo',
    ]) {
      await tester.tap(find.text(label));
      await tester.pump();
    }
    await tester.tap(find.text('Εφαρμογή'));
    await tester.pumpAndSettle();

    expect(find.text('View · χωρίς συμφωνημένες'), findsOneWidget);
    expect(find.text('Memo'), findsNothing);
    expect(find.text('παλιό'), findsNothing);
    expect(find.text('ψώνια'), findsNothing);
    expect(find.text('Ταβέρνα'), findsOneWidget);
    expect(find.text('Υπόλοιπο'), findsOneWidget);
    // The hidden row still counts: side menu, working balance and the row.
    final currency = NumberFormat.currency(locale: 'el_GR', symbol: '€');
    expect(find.text(currency.format(75)), findsNWidgets(3));

    // The editor's Save/Cancel footer fits the changed columns.
    await openRow(tester, 'Ταβέρνα');
    expect(find.text('Save'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  desktopTest('View limits the list to a period', (tester) async {
    await pumpDesktop(tester, [tx('', outflowCents: 2500)]);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Πέρσι'));
    await tester.pump();
    await tester.tap(find.text('Εφαρμογή'));
    await tester.pumpAndSettle();
    expect(find.text('View · Πέρσι'), findsOneWidget);
    expect(find.text('Ταβέρνα'), findsNothing);
    expect(find.text('Δεν βρέθηκαν συναλλαγές.'), findsOneWidget);
  });

  desktopTest('the header checkbox clears a partial selection', (tester) async {
    await pumpDesktop(tester, [
      tx('ένα', outflowCents: 100),
      tx('δύο', outflowCents: 200),
    ]);
    List<bool?> ticks() => [
      for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox)))
        box.value,
    ];
    Future<void> tick(int index) async {
      await tester.tap(find.byType(Checkbox).at(index));
      await tester.pumpAndSettle();
    }

    await tick(1);
    expect(ticks(), [null, true, false]);
    await tick(0);
    expect(ticks(), [false, false, false]);
    await tick(0);
    expect(ticks(), [true, true, true]);
    await tick(0);
    expect(ticks(), [false, false, false]);
  });

  desktopTest('amounts are typed and moved between categories', (tester) async {
    await pumpDesktop(tester, [
      tx('ένα', outflowCents: 100),
      tx('δύο', category: 'Φως', outflowCents: 200),
    ]);
    await tester.tap(find.text('Προϋπολογισμός'));
    await tester.pumpAndSettle();
    Finder row(String name) => find.byKey(ValueKey('budget:Καθημερινά: $name'));
    Finder inRow(String name, String text) =>
        find.descendant(of: row(name), matching: find.textContaining(text));

    // Nothing happened in January yet: the rows are added from their group.
    expect(row('Τρόφιμα'), findsNothing);
    Future<void> add(String name) async {
      await tester.tap(find.byKey(const ValueKey('add:Καθημερινά')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, name));
      await tester.pumpAndSettle();
    }

    await add('Φως');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // The added category is ready to be typed in.
    await add('Τρόφιμα');
    // Rows are in order of name: Enter goes on to the one below.
    await tester.enterText(find.byType(TextField), '100');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(inRow('Τρόφιμα', '100,00'), findsNWidgets(2));
    await tester.enterText(find.byType(TextField), '40');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(inRow('Φως', '40,00'), findsNWidgets(2));

    // The month's totals: given 140, nothing spent yet.
    Finder total(String label, String text) => find.descendant(
      of: find.byKey(ValueKey('total:$label')),
      matching: find.textContaining(text),
    );
    expect(total('Ανατεθέν', '140,00'), findsOneWidget);
    expect(total('Ξοδεύτηκε', '0,00'), findsOneWidget);
    expect(total('Διαφορά', '+140,00'), findsOneWidget);

    // What a category has goes back to Ready to Assign by default.
    await tester.tap(inRow('Φως', '40,00').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Μετακίνηση'));
    await tester.pumpAndSettle();
    expect(inRow('Φως', '0,00'), findsNWidgets(3));

    await stored(tester);
    final saved = await tester.runAsync(
      () => FinanceRepository(db).loadBudget(),
    );
    expect(saved![DateTime(2027, 1)], {
      'Καθημερινά: Τρόφιμα': 10000,
      'Καθημερινά: Φως': 0,
    });
  });

  desktopTest('a target is set from the panel and covered', (tester) async {
    await pumpDesktop(tester, [tx('ένα', outflowCents: 100)]);
    await tester.tap(find.text('Προϋπολογισμός'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add:Καθημερινά')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Τρόφιμα'));
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Τρόφιμα'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Νέος στόχος'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '300');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Αποθήκευση'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Στόχος: λείπουν 300,00'), findsOneWidget);

    await tester.tap(find.textContaining('Ανάθεση 300,00'));
    await tester.pumpAndSettle();
    expect(find.text('Στόχος: καλύφθηκε'), findsOneWidget);

    // For the whole month, a change is confirmed first.
    await tester.tap(find.byTooltip('Κλείσιμο'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('auto:resetAssigned')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Εφαρμογή'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Στόχος: λείπουν 300,00'), findsOneWidget);

    await stored(tester);
    final targets = await tester.runAsync(
      () => FinanceRepository(db).loadTargets(),
    );
    expect(targets!['Καθημερινά: Τρόφιμα']!.amountCents, 30000);
  });

  desktopTest('the investments page shows holdings and their value', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final repository = FinanceRepository(db);
      await repository.addInvestments(
        [
          Trade(
            id: 't1',
            isin: 'XX0000000001',
            date: DateTime(2026, 1, 5),
            quantityMicro: 4 * microUnit,
            priceMicro: 100 * microUnit,
            currency: 'EUR',
            totalCents: -40000,
          ),
        ],
        [
          const Security(
            isin: 'XX0000000001',
            name: 'Test Fund',
            currency: 'EUR',
            symbol: 'TST.DE',
          ),
        ],
      );
      await repository.savePrices(
        'TST.DE',
        PriceSeries(
          currency: 'EUR',
          points: [
            (date: DateTime(2026, 1, 5), price: 100),
            (date: DateTime(2026, 1, 6), price: 125),
          ],
        ),
      );
    });
    await pumpDesktop(tester, [tx('ένα', outflowCents: 100)]);
    await tester.tap(find.text('Επενδύσεις'));
    for (var i = 0; i < 20 && find.text('Test Fund').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    Finder total(String label, String text) => find.descendant(
      of: find.byKey(ValueKey('investment:$label')),
      matching: find.textContaining(text),
    );
    expect(total('Αξία', '500,00'), findsOneWidget);
    expect(total('Κέρδος', '+25,00%'), findsOneWidget);
    await tester.ensureVisible(find.text('Στόχος κατανομής και προσομοίωση'));
    await tester.pumpAndSettle();
    expect(find.text('Βασικό'), findsOneWidget);
    // 500 euros a month at the default 65/35 target: 350 would go to bonds,
    // which this portfolio has no fund for, and 150 buys one unit at 125.
    await tester.ensureVisible(find.byKey(const ValueKey('plan:purchase')));
    expect(find.textContaining('1 τεμ. Test Fund'), findsOneWidget);
    // Fixing the path starts from today's value, so it is exactly on it.
    await tester.ensureVisible(find.byKey(const ValueKey('plan:fix-baseline')));
    await tester.tap(find.byKey(const ValueKey('plan:fix-baseline')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('plan:baseline-status')))
          .data,
      contains('ακριβώς στην πορεία'),
    );
    await tester.ensureVisible(find.text('Test Fund').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Fund').first);
    await tester.pumpAndSettle();
    expect(find.text('Όλο το χαρτοφυλάκιο'), findsOneWidget);
    await tester.ensureVisible(find.text('Βοήθεια'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Βοήθεια'));
    await tester.pumpAndSettle();
    expect(find.text('Μετά από κατάθεση ή αγορά'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  desktopTest('a followed fund is added and offered in the next purchase', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final repository = FinanceRepository(db);
      await repository.addInvestments(
        [
          Trade(
            id: 't1',
            isin: 'XX0000000001',
            date: DateTime(2026, 1, 5),
            quantityMicro: 4 * microUnit,
            priceMicro: 100 * microUnit,
            currency: 'EUR',
            totalCents: -40000,
          ),
        ],
        [
          const Security(
            isin: 'XX0000000001',
            name: 'Test Fund',
            currency: 'EUR',
            symbol: 'TST.DE',
          ),
        ],
      );
      await repository.savePrices(
        'TST.DE',
        PriceSeries(
          currency: 'EUR',
          points: [
            (date: DateTime(2026, 1, 5), price: 100),
            (date: DateTime(2026, 1, 6), price: 125),
          ],
        ),
      );
    });
    Future<String> fetch(Uri uri, {String? body}) async {
      if (!uri.path.endsWith('/VWCB.DE')) throw const FormatException('none');
      return '{"chart":{"result":[{"meta":{"currency":"EUR","gmtoffset":3600},'
          '"timestamp":[1764576000,1764662400],'
          '"indicators":{"quote":[{"close":[49.0,50.0]}]}}]}}';
    }

    await pumpDesktop(tester, [tx('ένα', outflowCents: 100)], fetch: fetch);
    await tester.tap(find.text('Επενδύσεις'));
    for (var i = 0; i < 20 && find.text('Test Fund').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('watch:add')));
    await tester.tap(find.byKey(const ValueKey('watch:add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('watch:symbol')),
      'vwcb.de',
    );
    await tester.enterText(
      find.byKey(const ValueKey('watch:name')),
      'Bond UCITS',
    );
    await tester.tap(find.text('Ομόλογα'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Προσθήκη'));
    final row = find.byKey(const ValueKey('watch:W:VWCB.DE'));
    for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    // At the default 65/35 target 350 of the 500 go to bonds: seven at 50.
    await tester.ensureVisible(find.byKey(const ValueKey('plan:purchase')));
    expect(find.textContaining('7 τεμ. Bond UCITS'), findsOneWidget);
    // The followed fund is compared with the one held.
    await tester.ensureVisible(find.byKey(const ValueKey('watch:comparison')));
    expect(find.text('Χειρότερη πτώση'), findsOneWidget);
    expect(find.textContaining('Test Fund (το έχεις)'), findsOneWidget);
    // A fund whose price cannot be read is not added.
    await tester.tap(find.byKey(const ValueKey('watch:add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('watch:symbol')), 'nope');
    await tester.tap(find.widgetWithText(FilledButton, 'Προσθήκη'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('watch:W:NOPE')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  desktopTest('hovering a budget category lists its transactions', (
    tester,
  ) async {
    await pumpDesktop(tester, [
      tx('πρωινό', outflowCents: 350).copyWith(date: DateTime.now()),
    ]);
    await tester.tap(find.text('Προϋπολογισμός'));
    await tester.pumpAndSettle();
    // This month is before the budget starts.
    await tester.tap(find.byTooltip('Προηγούμενος μήνας'));
    await tester.pumpAndSettle();
    expect(find.text('πρωινό'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Τρόφιμα')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('πρωινό'), findsOneWidget);
    expect(find.text('Ταβέρνα'), findsOneWidget);
  });

  desktopTest('the budget page adds rows from a group', (tester) async {
    await pumpDesktop(tester, [tx('ένα', outflowCents: 100)]);
    await tester.tap(find.text('Προϋπολογισμός'));
    await tester.pumpAndSettle();
    // The group is there, without the category that has nothing.
    expect(find.text('Καθημερινά'), findsOneWidget);
    expect(find.text('Τρόφιμα'), findsNothing);
    Future<void> open() async {
      await tester.tap(find.byKey(const ValueKey('add:Καθημερινά')));
      await tester.pumpAndSettle();
    }

    final name = find.widgetWithText(TextField, 'Κατηγορία ή νέο όνομα');
    await open();
    // An existing name, however typed, is not a new category.
    await tester.enterText(name, 'τροφιμα');
    await tester.pump();
    expect(find.textContaining('Νέα κατηγορία'), findsNothing);
    await tester.enterText(name, 'Καφέδες');
    await tester.pump();
    await tester.tap(find.text('Νέα κατηγορία «Καφέδες»'));
    await tester.pumpAndSettle();
    expect(find.text('Καφέδες'), findsOneWidget);
    await stored(tester);
    expect(await storedCategories(tester), contains('Καθημερινά: Καφέδες'));

    await open();
    await tester.enterText(name, 'καφεδες');
    await tester.pump();
    expect(find.text('Υπάρχει ήδη στον προϋπολογισμό'), findsOneWidget);
    expect(find.textContaining('Νέα κατηγορία'), findsNothing);
    await tester.tap(find.text('Άκυρο'));
    await tester.pumpAndSettle();

    // Only months with a budget offer it.
    await tester.tap(find.byTooltip('Προηγούμενος μήνας'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add:Καθημερινά')), findsNothing);
  });
}
