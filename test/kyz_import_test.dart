import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/kyz_import.dart';
import 'package:financial_app/main.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Synthetic data only.
KyzVisit visit(
  String id, {
  String surname = 'ΔΟΚΙΜΟΣ',
  int cents = 3000,
  String way = 'Μετρητά',
  DateTime? date,
  DateTime? paid,
  bool notPaid = false,
  bool fromPharmacy = false,
  String pharmacy = '',
  bool deleted = false,
  int modified = 1,
}) => KyzVisit(
  id: id,
  visitDate: date ?? DateTime(2026, 12, 14),
  paidDate: paid,
  notPaid: notPaid,
  cents: cents,
  way: way,
  place: 1,
  fromPharmacy: fromPharmacy,
  pharmacy: pharmacy,
  surname: surname,
  name: 'Α',
  deleted: deleted,
  modified: modified,
);

KyzPlan plan(
  List<KyzVisit> visits, [
  List<Transaction> existing = const [],
  Set<String> deletedIds = const {},
]) => planKyzImport(
  entries: kyzEntries(visits),
  existing: existing,
  deletedIds: deletedIds,
  since: DateTime(2026, 12, 13),
);

Transaction byHand(
  String memo,
  int cents, {
  String account = 'Πορτοφόλι',
  DateTime? date,
}) => Transaction(
  account: account,
  flag: '',
  date: date ?? DateTime(2026, 12, 14),
  payee: 'Ασθενείς',
  category: 'Ready to Assign',
  categoryGroup: 'Inflow',
  memo: memo,
  outflowCents: 0,
  inflowCents: cents,
  cleared: 'Uncleared',
);

class _Source implements KyzSource {
  _Source(this.visits);
  final List<KyzVisit> visits;

  @override
  Future<List<KyzVisit>> read(DateTime since) async => visits;
}

void main() {
  test('a paid visit becomes income, once', () {
    final visits = [
      visit('1'),
      visit('2', way: 'Τράπεζα/Πειραιώς Business'),
      visit('3', notPaid: true),
      visit('4', way: 'ΕΟΠΥΥ'),
      visit('5', date: DateTime(2026, 12, 12)),
      visit('6', deleted: true),
    ];
    final added = plan(visits).added;
    expect(added.map((t) => t.account), ['Πορτοφόλι', '2. Πειραιώς Business']);
    expect(added.first.payee, 'Ασθενείς');
    expect(added.first.memo, 'Α. ΔΟΚΙΜΟΣ (Ιατρείο)');
    expect(added.first.inflowCents, 3000);
    final again = plan(visits, added);
    expect([again.added, again.removed], [isEmpty, isEmpty]);
    expect(again.updated, isEmpty);
    // A deleted row stays deleted.
    expect(plan(visits, [], {added.first.id}).added, hasLength(1));
  });

  test('a visit paid later is entered on the day it was paid', () {
    final added = plan([
      visit(
        '1',
        date: DateTime(2026, 11, 1),
        notPaid: true,
        paid: DateTime(2026, 12, 15),
      ),
    ]).added;
    expect(added.single.date, DateTime(2026, 12, 15));
  });

  test('changes made there arrive; edits made here stay', () {
    final row = plan([visit('1')]).added.single;
    final edited = row.copyWith(memo: 'Α. ΔΟΚΙΜΟΣ από Β. (Ιατρείο)');
    // The visit was touched, but nothing that shows here changed.
    expect(plan([visit('1', modified: 5)], [edited]).updated, isEmpty);
    final changed = plan([visit('1', cents: 5000, modified: 5)], [edited]);
    expect(changed.updated.values.single.inflowCents, 5000);
    // The other computer's older copy changes nothing back.
    expect(
      plan([visit('1')], [changed.updated.values.single]).updated,
      isEmpty,
    );
    final gone = plan([visit('1', deleted: true, modified: 5)], [row]);
    expect(gone.removed, [row]);
    final reconciled = row.copyWith(cleared: 'Reconciled');
    expect(
      plan([visit('1', deleted: true, modified: 5)], [reconciled]).removed,
      isEmpty,
    );
  });

  test('a pharmacy pays one sum per day, without patient names', () {
    KyzVisit owed(String id, {int modified = 1}) => visit(
      id,
      cents: 1000,
      notPaid: true,
      paid: DateTime(2026, 12, 15),
      fromPharmacy: true,
      pharmacy: 'ΠΟΠΠΗΣ-ΧΟΝΔΡΟΥ',
      modified: modified,
    );
    final first = plan([owed('1'), owed('2')]).added;
    expect(first.single.memo, 'ΦΑΡΜΑΚΕΙΟ ΠΧΧ');
    expect(first.single.inflowCents, 2000);
    // One more settled the same day: the same row, with the new sum.
    final more = plan([owed('1'), owed('2'), owed('3', modified: 2)], first);
    expect(more.added, isEmpty);
    expect(more.updated.values.single.inflowCents, 3000);
    // Not paid yet: nothing.
    expect(
      plan([
        visit('4', notPaid: true, fromPharmacy: true, pharmacy: 'ΚΡΑΝΙΩΤΗΣ'),
      ]).added,
      isEmpty,
    );
  });

  test('the loan pharmacy\'s money goes on to the loans account', () {
    final added = plan([
      visit(
        '1',
        notPaid: true,
        paid: DateTime(2026, 12, 15),
        fromPharmacy: true,
        pharmacy: 'ΛΥΚΟΥΡΓΙΑ',
      ),
    ]).added;
    expect(added, hasLength(3));
    final [income, loan, other] = added;
    expect(income.splitId, isNotNull);
    expect(loan.splitId, income.splitId);
    expect(loan.payee, 'Transfer : Δανεικά');
    expect(loan.categoryGroup, 'Δανεικά');
    expect(loan.category, 'Νικούλα');
    expect(income.netCents + loan.netCents, 0);
    expect(other.account, 'Δανεικά');
    expect(other.payee, 'Transfer : Πορτοφόλι');
    expect(other.inflowCents, 3000);
    expect(other.transferLinkId, loan.transferLinkId);
    expect(added.map((t) => t.memo).toSet(), {'ΦΑΡΜΑΚΕΙΟ ΛΝΚ'});
  });

  test('what was written by hand or in YNAB is not entered again', () {
    final visits = [
      visit('1', surname: 'ΠΡΩΤΟΣ'),
      visit('2', surname: 'ΔΕΥΤΕΡΟΣ'),
      visit('3', surname: 'ΤΡΙΤΟΣ', way: 'Τράπεζα/Εθνική'),
      visit('4', surname: 'ΑΛΛΟΣ'),
    ];
    final mine = [
      // Two patients in one row.
      byHand('Α. ΠΡΩΤΟΣ + Β. ΔΕΥΤΕΡΟΣ (Ιατρείο)', 6000),
      // Another account of the bank, a day off.
      byHand(
        'Α. ΤΡΙΤΟΣ από Χ. (Άυλη)',
        3000,
        account: '4. Εθνική Business',
        date: DateTime(2026, 12, 15),
      ),
    ];
    expect(plan(visits, mine).added.map((t) => t.memo), ['Α. ΑΛΛΟΣ (Ιατρείο)']);
  });

  test('a YNAB import keeps only what YNAB does not have', () {
    final rows = plan([
      visit('1', surname: 'ΠΡΩΤΟΣ'),
      visit('2', surname: 'ΔΕΥΤΕΡΟΣ'),
      visit(
        '3',
        notPaid: true,
        paid: DateTime(2026, 12, 15),
        fromPharmacy: true,
        pharmacy: 'ΛΥΚΟΥΡΓΙΑ',
      ),
    ]).added;
    final kept = kyzRowsToKeep(rows, [
      byHand('Α. ΠΡΩΤΟΣ (Ιατρείο)', 3000),
      byHand('ΦΑΡΜΑΚΕΙΟ ΛΝΚ', 3000, date: DateTime(2026, 12, 15)),
    ]);
    expect(kept.map((t) => t.memo), ['Α. ΔΕΥΤΕΡΟΣ (Ιατρείο)']);
  });

  test('a deleted visit takes its row with it', () {
    final row = plan([visit('1')]).added.single;
    final deletion = KyzVisit.parse('D\t1\t2026-12-14 10:00:00.000')!;
    expect(deletion.deleted, isTrue);
    expect(plan([deletion], [row]).removed, [row]);
    expect(plan([deletion]).added, isEmpty);
  });

  test('a pharmacy payment follows the visits that leave it', () {
    KyzVisit owed(
      String id, {
      String pharmacy = 'ΠΟΠΠΗΣ-ΧΟΝΔΡΟΥ',
      DateTime? paid,
      int modified = 1,
    }) => visit(
      id,
      cents: 1000,
      notPaid: true,
      paid: paid ?? DateTime(2026, 12, 15),
      fromPharmacy: true,
      pharmacy: pharmacy,
      modified: modified,
    );
    KyzVisit gone(String id) => visit(id, cents: 0, deleted: true, modified: 9);
    final rows = plan([owed('1'), owed('2')]).added;
    // The other computer has only one of the two yet.
    expect(plan([owed('1')], rows).updated, isEmpty);
    final less = plan([owed('1'), gone('2')], rows).updated.values.single;
    expect(less.inflowCents, 1000);
    expect(plan([owed('1'), owed('2')], [less]).updated, isEmpty);
    expect(plan([gone('1'), gone('2')], rows).removed, rows);
    // Settled again on another day: it moves there.
    final moved = plan([
      owed('1', paid: DateTime(2026, 12, 16), modified: 9),
      owed('2', paid: DateTime(2026, 12, 16), modified: 9),
    ], rows);
    expect(moved.removed, rows);
    expect(moved.added.single.date, DateTime(2026, 12, 16));
    // The loan pharmacy's three rows go together.
    final loan = plan([owed('3', pharmacy: 'ΛΥΚΟΥΡΓΙΑ')]).added;
    expect(plan([gone('3')], loan).removed.toSet(), loan.toSet());
  });

  test('a row removed with its payment comes back with it', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = FinanceRepository(db);
    final [mine, theirs] = plan([visit('1'), visit('2')]).added;
    await repository.saveChanges(upserts: [mine, theirs]);
    await repository.saveChanges(deletedIds: [mine.id, theirs.id]);
    await repository.markRemovedByKyz([theirs.id]);
    expect(await repository.deletedTransactionIds(), {mine.id});
    await repository.saveChanges(upserts: [theirs]);
    expect(await repository.loadTransactions(), [theirs]);
  });

  test('a line of sqlcmd output is one visit', () {
    final parsed = KyzVisit.parse(
      [
        'V', 'ABC', '2026-12-14', 'NULL', '0', '3000', 'Μετρητά', '2', '0',
        'NULL', 'ΔΟΚΙΜΟΣ', 'Α', '0', '2026-12-14 10:00:00.000', //
      ].join('\t'),
    )!;
    expect(parsed.id, 'abc');
    expect(parsed.paidDate, isNull);
    expect(parsed.cents, 3000);
    expect(parsed.place, 2);
    expect(KyzVisit.parse('(2 rows affected)'), isNull);
  });

  testWidgets('the app enters the payments by itself', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initializeDateFormatting('el_GR');
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('overflowed')) return;
      original?.call(details);
    };
    await tester.runAsync(
      () => FinanceRepository(db).replaceAll([
        byHand('παλιό', 100, date: DateTime(2026, 9, 1)),
        // Entered before these rows had a flag.
        plan([visit('2')]).added.single.copyWith(flag: ''),
      ]),
    );
    await tester.pumpWidget(
      FinancialApp(
        openDatabase: () => db,
        kyzSource: _Source([visit('1'), visit('2')]),
      ),
    );
    List<Transaction> stored = const [];
    for (var i = 0; i < 40 && stored.length < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      stored = (await tester.runAsync(
        () => FinanceRepository(db).loadTransactions(),
      ))!;
    }
    FlutterError.onError = original;
    expect(stored, hasLength(3));
    final generated = stored.where(
      (t) => t.bankRef?.startsWith('kyz:') ?? false,
    );
    expect(generated.map((t) => t.flag), ['Green', 'Green']);
  });
}
