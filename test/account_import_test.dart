import 'dart:convert';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:file_picker/file_picker.dart';
import 'package:financial_app/data/account_import.dart';
import 'package:financial_app/data/bank_import.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/main.dart';
import 'package:financial_app/models/reconciliation.dart';
import 'package:financial_app/models/transaction.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bank = '1. Πειραιώς';
const other = '2. Πειραιώς Business';

String line(
  String type,
  String date,
  String comment,
  String amount,
  String balance,
) => 'Άλλο\t$type\t$date\t$comment\t$amount EUR\t$balance EUR';

/// Newest first; it starts from 1.000,00.
final statement = [
  'Τράπεζα Πειραιώς',
  'Κινήσεις Λογαριασμών',
  'ΤΑΜΙΕΥΤΗΡΙΟ GR00 0000 0000 0000 0000 0000 510',
  line('ΕΠΙΣΤΡΟΦΗ ΕΜΒΑΣΜΑΤΟΣ', '21/12/2026', 'Δεσμευμένος', '500,00', '897,41'),
  line(
    'ΕΞΕΡΧΟΜΕΝΟ ΕΜΒΑΣΜΑ',
    '20/12/2026',
    'ΥΠΕΡ NAME MIBREM123456',
    '-500,00',
    '397,41',
  ),
  line(
    'ΑΓΟΡΑ ΜΕ ΚΑΡΤΑ',
    '15/12/2026',
    'SHOP ONE ATHENS 40,00 EUR 441029xxxxxx0000',
    '-40,00',
    '897,41',
  ),
  line(
    'ΕΞΟΦΛΗΣΗ ΛΟΓΑΡΙΑΣΜΟΥ',
    '10/12/2026',
    'ΕΥΔΑΠ ΑΕ 1202600084780342',
    '-12,00',
    '937,41',
  ),
  line(
    'ΠΡΟΜΗΘ.ΜΕΤΑΤΡ.ΣΥΝ/ΤΟΣ',
    '07/12/2026',
    'SUBMETA SOMETHING',
    '-2,59',
    '949,41',
  ),
  line(
    'ΕΙΣΕΡΧΟΜΕΝΟ ΕΜΒΑΣΜΑ',
    '02/12/2026',
    'B/O PERSON ONE / F26TI1',
    '30,00',
    '952,00',
  ),
  line(
    'ΑΓΟΡΑ ΜΕ ΚΑΡΤΑ',
    '01/12/2026',
    'SHOP TWO 78,00 EUR 441029xxxxxx0000',
    '-78,00',
    '922,00',
  ),
  'Ημερομηνία Ενημέρωσης',
].join('\n');

Transaction tx(
  String payee,
  DateTime date,
  int cents, {
  String account = bank,
  String cleared = 'Uncleared',
}) => Transaction(
  account: account,
  flag: '',
  date: date,
  payee: payee,
  category: '',
  categoryGroup: '',
  memo: '',
  outflowCents: cents < 0 ? -cents : 0,
  inflowCents: cents > 0 ? cents : 0,
  cleared: cleared,
);

final register = [
  tx('Opening', DateTime(2026, 11, 1), 100000, cleared: 'Reconciled'),
  tx(reconcileAdjustmentPayee, DateTime(2026, 12, 5), -700),
  tx('Shop One', DateTime(2026, 12, 13), -4000),
  // Two entries the bank charged as one.
  tx('Shop Two', DateTime(2026, 11, 29), -5000),
  tx('Shop Three', DateTime(2026, 11, 29), -2800),
  tx('Submeta', DateTime(2026, 12, 5), -255),
  tx('ΕΥΔΑΠ', DateTime(2026, 12, 10), -1200, account: other),
  tx('Cash', DateTime(2026, 12, 8), -500),
  // Not booked by the bank yet.
  tx('Today', DateTime(2026, 12, 21), -900),
];

int balanceOf(Iterable<Transaction> rows) => rows
    .where((t) => t.account == bank && t.payee != 'Today')
    .fold(0, (sum, t) => sum + t.netCents);

final class _File extends PlatformFile {
  _File(this.text);
  final String text;

  @override
  String get name => 'statement.txt';

  @override
  Future<Uint8List> readAsBytes() async => utf8.encode(text);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_File(statement)];
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  BankImportPlan plan(List<Transaction> rows) => planAccountImport(
    file: parsePiraeusAccountStatement(statement),
    account: bank,
    existing: rows,
  );

  test('finds what is missing, differs, or is not at the bank', () {
    final result = plan(register);
    final check = result.check!;
    expect(check.bankCents, 89741);
    expect(check.dropped, 2);
    expect(result.fresh.map((l) => l.line.description), ['PERSON ONE']);
    expect(check.fixes.map((f) => f.rows.single.payee), ['ΕΥΔΑΠ', 'Submeta']);
    expect(check.fixes.last.rows.single.outflowCents, 259);
    expect(check.fixes.first.rows.single.account, bank);
    expect(check.absent.map((a) => a.rows.first.payee), ['Cash']);
    expect(result.stamped.map((t) => t.payee).toSet(), {
      'Shop One',
      'Shop Two',
      'Shop Three',
    });
    expect(result.stamped.every((t) => t.cleared == 'Reconciled'), isTrue);
  });

  test('a transfer tried twice in a day has two references', () {
    final attempt = line(
      'ΕΞΕΡΧΟΜΕΝΟ ΕΜΒΑΣΜΑ',
      '02/12/2026',
      'ΥΠΕΡ NAME',
      '-500,00',
      '397,41',
    );
    final lines = parsePiraeusAccountStatement(
      '$attempt\n$attempt',
    ).statement.lines;
    expect(lines.map((l) => l.reference).toSet(), hasLength(2));
  });

  test('money sent back is not from the shop it was spent at', () {
    final text = [
      line(
        'ΕΙΣΕΡΧΟΜΕΝΟ ΕΜΒΑΣΜΑ',
        '20/12/2026',
        'B/O PERSON TWO',
        '60,00',
        '1.144,00',
      ),
      line(
        'ΕΙΣΕΡΧΟΜΕΝΟ ΕΜΒΑΣΜΑ',
        '04/12/2026',
        'B/O PERSON TWO',
        '84,00',
        '1.084,00',
      ),
    ].join('\n');
    final result = planAccountImport(
      file: parsePiraeusAccountStatement(text),
      account: bank,
      existing: [
        tx('Shop', DateTime(2026, 11, 1), -3000),
        tx('Shop', DateTime(2026, 11, 2), -2000),
        tx('Shop', DateTime(2026, 12, 4), 8400),
      ],
    );
    expect(result.fresh.single.parts.single.payee, 'PERSON TWO');
  });

  test('an entry from the card’s file takes the amount debited', () {
    final text = line(
      'ΑΓΟΡΑ ΜΕ ΚΑΡΤΑ',
      '10/12/2026',
      'WOLT ATHENS 44,00 EUR 441029xxxxxx0000',
      '-44,00',
      '956,00',
    );
    final authorised = tx('Wolt', DateTime(2026, 12, 8), -5600);
    Transaction split(String payee, int cents, String account) => tx(
      payee,
      DateTime(2026, 12, 8),
      cents,
      account: account,
    ).copyWith(transferLinkId: 'link');
    BankImportPlan of(List<Transaction> rows) => planAccountImport(
      file: parsePiraeusAccountStatement(text),
      account: bank,
      existing: rows,
    );

    final result = of([authorised.copyWith(bankRef: 'card-1')]);
    final row = result.check!.fixes.single.rows.single;
    expect(row.outflowCents, 4400);
    expect(row.bankRef, 'card-1');
    expect(result.fresh, isEmpty);
    expect(result.check!.absent, isEmpty);

    // Half of it lent: both sides of the transfer follow.
    final shared = of([
      split(
        'Wolt',
        -2800,
        bank,
      ).copyWith(splitId: 's', bankRef: 'card-1', transferLinkId: 'own'),
      split(
        'Transfer : $other',
        -2800,
        bank,
      ).copyWith(splitId: 's', bankRef: 'card-1'),
      split('Transfer : $bank', 2800, other),
    ]);
    expect(shared.check!.fixes.single.rows.map((t) => t.netCents), [
      -2200,
      -2200,
      2200,
    ]);

    // Typed by hand: not from the card's file, so it is not touched.
    expect(of([authorised]).check!.fixes, isEmpty);
  });

  test('the adjustment makes the balance the bank’s, once', () {
    List<Transaction> apply(List<Transaction> rows) {
      final result = plan(rows);
      final changed = {
        for (final t in result.stamped) t.id: t,
        for (final fix in result.check!.fixes)
          for (final t in fix.rows) t.id: t,
      };
      var after = [
        for (final t in rows) changed[t.id] ?? t,
        for (final item in result.fresh)
          ...buildBankRows(
            line: item.line,
            account: bank,
            parts: item.parts,
            accounts: {bank, other},
          ),
      ];
      final adjustment = result.check!.adjust(
        after,
        today: DateTime(2026, 12, 26),
      );
      final updated = {for (final t in adjustment.change) t.id: t};
      final removed = {for (final t in adjustment.remove) t.id};
      after = [
        for (final t in after)
          if (!removed.contains(t.id)) updated[t.id] ?? t,
        ...adjustment.add,
      ];
      return after;
    }

    final once = apply(register);
    expect(balanceOf(once), 89741);
    final twice = apply(once);
    expect(twice.length, once.length);
    expect(balanceOf(twice), 89741);
    expect(plan(twice).fresh, isEmpty);
    expect(plan(twice).check!.fixes, isEmpty);
  });

  testWidgets('Import Τράπεζας corrects an account from its statement', (
    tester,
  ) async {
    await initializeDateFormatting('el_GR');
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    FilePickerPlatform.instance = _Picker();
    tester.view.physicalSize = const Size(1900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('overflowed')) return;
      original?.call(details);
    };
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    try {
      await tester.runAsync(() => FinanceRepository(db).replaceAll(register));
      await tester.pumpWidget(FinancialApp(openDatabase: () => db));
      await settle();
      // The button is for Windows. Only now: starting up as Windows would
      // back the database up into the real Dropbox.
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.tap(find.text(bank).first);
      await settle();
      await tester.tap(find.text('Import Τράπεζας'));
      await settle();
      expect(find.text('Διορθώσεις'), findsOneWidget);
      expect(find.textContaining('Διόρθωση συμφωνίας'), findsOneWidget);
      await tester.tap(find.text('Εισαγωγή (1)'));
      await settle();
      final rows = (await tester.runAsync(
        () => FinanceRepository(db).loadTransactions(),
      ))!;
      expect(balanceOf(rows), 89741);
      expect(rows.where((t) => t.account == other), isEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      FlutterError.onError = original;
    }
  });
}
