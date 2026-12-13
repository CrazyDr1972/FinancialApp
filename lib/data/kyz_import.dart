/// Payments from the doctor's patient program (KYZ_Patients), entered here as
/// income by themselves. Its SQL Server database is only read.
///
/// A visit becomes one inflow; what a pharmacy pays becomes one inflow per
/// payment date. Ids come from the visit's `SyncId` (the same on both
/// computers) or from the pharmacy and date, so the desktop and the laptop
/// agree and nothing is entered twice.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/ids.dart';
import '../models/transaction.dart';

/// Payments before this day were entered by hand.
final kyzStartDate = DateTime(2026, 12, 13);

const _payee = 'Ασθενείς';
const _loanAccount = 'Δανεικά';

/// The pharmacy whose money always goes on to the loans account.
const _loanPharmacy = 'ΛΥΚΟΥΡΓΙΑ';

const _accounts = {
  'Μετρητά': 'Πορτοφόλι',
  'Κάρτα': 'Viva Wallet',
  'Revolut': 'Revolut',
  'Τράπεζα/Πειραιώς': '1. Πειραιώς',
  'Τράπεζα/Πειραιώς Business': '2. Πειραιώς Business',
  'Τράπεζα/Εθνική': '3. Εθνική',
  'Τράπεζα/Εθνική Business': '4. Εθνική Business',
  'Τράπεζα/Alphabank': '5. AlphaBank',
  'Τράπεζα/Alphabank Business': '6. Alphabank Business',
};

/// Paid by the insurer; those are entered by hand.
const _insurerWays = {'ΕΟΠΥΥ', 'ΕΔΟΕΑΠ'};

const _places = {1: 'Ιατρείο', 2: "Κατ'οίκον", 3: 'Άυλη'};

/// How the user writes each pharmacy in the memo.
const _pharmacyNames = {
  'ΠΟΠΠΗΣ-ΧΟΝΔΡΟΥ': 'ΠΧΧ',
  'ΛΥΚΟΥΡΓΙΑ': 'ΛΝΚ',
  'ΠΑΝΟΥΡΓΙΑΣ': 'ΠΝΓ',
  'ΚΡΑΝΙΩΤΗΣ': 'ΚΧ',
};

/// One visit as the patient program has it.
class KyzVisit {
  const KyzVisit({
    required this.id,
    required this.visitDate,
    required this.cents,
    this.paidDate,
    this.notPaid = false,
    this.way = '',
    this.place,
    this.fromPharmacy = false,
    this.pharmacy = '',
    this.surname = '',
    this.name = '',
    this.deleted = false,
    this.modified = 0,
  });

  /// One line of the query's output: the columns, separated by tabs, after a
  /// `V`; null for any other line.
  static KyzVisit? parse(String line) {
    final fields = line.trimRight().split('\t');
    if (fields.length != 14 || fields.first != 'V') return null;
    String text(int index) => fields[index].trim();
    DateTime? date(int index) => DateTime.tryParse(text(index));
    return KyzVisit(
      id: text(1).toLowerCase(),
      visitDate: date(2) ?? DateTime(1900),
      paidDate: date(3),
      notPaid: text(4) == '1',
      cents: int.tryParse(text(5)) ?? 0,
      way: text(6),
      place: int.tryParse(text(7)),
      fromPharmacy: text(8) == '1',
      pharmacy: text(9),
      surname: text(10),
      name: text(11),
      deleted: text(12) == '1',
      modified: date(13)?.millisecondsSinceEpoch ?? 0,
    );
  }

  final String id;
  final DateTime visitDate;
  final DateTime? paidDate;
  final bool notPaid;
  final int cents;
  final String way;
  final int? place;
  final bool fromPharmacy;
  final String pharmacy;
  final String surname;
  final String name;
  final bool deleted;

  /// When the visit was last changed there (ms).
  final int modified;
}

/// Where the visits come from.
abstract class KyzSource {
  /// Visits made or paid from [since] on.
  Future<List<KyzVisit>> read(DateTime since);
}

/// The patient program's database on this computer, read with `sqlcmd`.
class KyzSqlSource implements KyzSource {
  KyzSqlSource(this.server);

  final String server;

  /// The computers the patient program runs on, with their SQL Server.
  static const _servers = {
    'CRAZYDR': 'CRAZYDR',
    'LAPTOP-V9QMOQIK': r'LAPTOP-V9QMOQIK\SQLEXPRESS',
  };

  /// Null where the patient program does not run.
  static KyzSqlSource? forThisComputer() {
    if (!Platform.isWindows) return null;
    final server = _servers[Platform.localHostname.toUpperCase()];
    return server == null ? null : KyzSqlSource(server);
  }

  @override
  Future<List<KyzVisit>> read(DateTime since) async {
    final day = since.toIso8601String().substring(0, 10).replaceAll('-', '');
    // SQL Server 2012 (the desktop's) has no JSON output: one text per row.
    final query =
        "SET NOCOUNT ON; SELECT CAST(CONCAT('V', CHAR(9), v.SyncId, CHAR(9), "
        'CONVERT(char(10), v.Visit_Date, 23), CHAR(9), '
        'CONVERT(char(10), v.IsNotPaid_Date, 23), CHAR(9), '
        'v.IsNotPaid, CHAR(9), '
        'CAST(ISNULL(v.Compensation, 0) * 100 AS bigint), CHAR(9), '
        'v.WayOfPayment, CHAR(9), v.PlaceOfVisit, CHAR(9), '
        'v.FromPharmacy, CHAR(9), p.Pharmacy, CHAR(9), '
        'p.Surname, CHAR(9), p.Name, CHAR(9), '
        'CAST(v.IsDeleted AS int), CHAR(9), '
        'CONVERT(char(23), v.ModifiedAtUtc, 126)) AS nvarchar(max)) '
        'FROM dbo.VisitList v INNER JOIN dbo.PatientData p '
        'ON p.Id = v.PatientId '
        "WHERE v.Visit_Date >= '$day' OR v.IsNotPaid_Date >= '$day';";
    // Old versions of sqlcmd write Greek properly only as Unicode to a file.
    // The file holds patient names, so it goes as soon as it is read.
    final folder = await Directory.systemTemp.createTemp('financial_app_kyz');
    try {
      final file = File('${folder.path}${Platform.pathSeparator}visits.txt');
      final result = await Process.run('sqlcmd', [
        ...['-S', server, '-d', 'KYZ_PATIENTS2019', '-E', '-C', '-b'],
        ...['-l', '5', '-y', '0', '-u', '-o', file.path, '-Q', query],
      ]).timeout(const Duration(seconds: 30));
      final output = await file.exists()
          ? _decodeUtf16(await file.readAsBytes())
          : '';
      if (result.exitCode != 0) {
        throw StateError('sqlcmd ${result.exitCode}: ${output.trim()}');
      }
      return [
        for (final line in const LineSplitter().convert(output))
          ?KyzVisit.parse(line),
      ];
    } finally {
      await folder.delete(recursive: true);
    }
  }

  static String _decodeUtf16(List<int> bytes) {
    final start = bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe
        ? 2
        : 0;
    return String.fromCharCodes([
      for (var i = start; i + 1 < bytes.length; i += 2)
        bytes[i] | bytes[i + 1] << 8,
    ]);
  }
}

/// What one payment should look like here: a row, or for the loan pharmacy
/// the split that passes the money on and its other side. No rows with money
/// ([cents] 0) means the payment is no longer one.
class KyzEntry {
  const KyzEntry({
    required this.rows,
    required this.cents,
    required this.modified,
  });

  /// The income row first.
  final List<Transaction> rows;
  final int cents;
  final int modified;

  DateTime get date => rows.first.date;
}

String _day(DateTime date) => date.toIso8601String().substring(0, 10);

/// The entries for [visits]; visits paid in an unknown way are left out.
List<KyzEntry> kyzEntries(List<KyzVisit> visits) {
  final entries = <KyzEntry>[];
  final pharmacies = <(String, DateTime, String), List<KyzVisit>>{};
  for (final visit in visits) {
    final paid = visit.paidDate ?? (visit.notPaid ? null : visit.visitDate);
    if (visit.fromPharmacy) {
      // A pharmacy has paid only once a payment date is set.
      final date = visit.paidDate;
      if (date != null) {
        pharmacies
            .putIfAbsent((visit.pharmacy, date, visit.way), () => [])
            .add(visit);
      }
    }
    final account = _accounts[visit.way];
    final live =
        !visit.fromPharmacy &&
        !visit.deleted &&
        paid != null &&
        visit.cents > 0 &&
        !_insurerWays.contains(visit.way);
    if (live && account == null) continue;
    final place = _places[visit.place];
    final initial = visit.name.isEmpty ? '' : '${visit.name[0]}. ';
    entries.add(
      _entry(
        key: 'kyz:visit:${visit.id}',
        account: account ?? '',
        date: paid ?? visit.visitDate,
        memo: '$initial${visit.surname}${place == null ? '' : ' ($place)'}',
        cents: live ? visit.cents : 0,
        modified: visit.modified,
      ),
    );
  }
  for (final MapEntry(key: (pharmacy, date, way), value: group)
      in pharmacies.entries) {
    final account = _accounts[way];
    if (account == null) continue;
    entries.add(
      _entry(
        key: 'kyz:pharmacy:$pharmacy:${_day(date)}:$way',
        account: account,
        date: date,
        memo: 'ΦΑΡΜΑΚΕΙΟ ${_pharmacyNames[pharmacy] ?? pharmacy}',
        cents: group.fold(0, (sum, v) => sum + (v.deleted ? 0 : v.cents)),
        modified: group.fold(0, (at, v) => v.modified > at ? v.modified : at),
        loan: pharmacy == _loanPharmacy,
      ),
    );
  }
  return entries;
}

KyzEntry _entry({
  required String key,
  required String account,
  required DateTime date,
  required String memo,
  required int cents,
  required int modified,
  bool loan = false,
}) {
  // What the row was made from, to tell a change there from an edit here.
  final content = stableId('$account|${_day(date)}|$memo').substring(0, 8);
  final ref = 'kyz:$modified:$cents:$content';
  Transaction row({
    required String id,
    required String account,
    required String payee,
    String group = '',
    required String category,
    int inflow = 0,
    int outflow = 0,
    String? splitId,
    String? link,
  }) => Transaction(
    id: id,
    account: account,
    flag: '',
    date: date,
    payee: payee,
    categoryGroup: group,
    category: category,
    memo: memo,
    outflowCents: outflow,
    inflowCents: inflow,
    cleared: 'Uncleared',
    splitId: splitId,
    transferLinkId: link,
    bankRef: ref,
  );

  final splitId = loan ? stableId('$key:split') : null;
  final link = stableId('$key:link');
  return KyzEntry(
    cents: cents,
    modified: modified,
    rows: [
      row(
        id: stableId(key),
        account: account,
        payee: _payee,
        group: 'Inflow',
        category: 'Ready to Assign',
        inflow: cents,
        splitId: splitId,
      ),
      if (loan) ...[
        row(
          id: stableId('$key:loan'),
          account: account,
          payee: 'Transfer : $_loanAccount',
          group: _loanAccount,
          category: 'Νικούλα',
          outflow: cents,
          splitId: splitId,
          link: link,
        ),
        row(
          id: stableId('$key:loan-other'),
          account: _loanAccount,
          payee: 'Transfer : $account',
          category: 'Category not needed',
          inflow: cents,
          link: link,
        ),
      ],
    ],
  );
}

/// The part of a memo that names who paid: the surname, or the pharmacy.
String _who(String memo) => memo
    .replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '')
    .replaceFirst(RegExp(r'^\S\.\s*'), '')
    .trim()
    .toUpperCase();

/// Whether [memo] names [who] (as whole words).
bool _names(String memo, String who) {
  const letter = 'A-ZΑ-ΩΆΈΉΊΌΎΏΪΫ';
  return RegExp(
    '(^|[^$letter])${RegExp.escape(who)}(\$|[^$letter])',
  ).hasMatch(memo.toUpperCase());
}

/// The ids of those of the generated income rows [rows] whose money is
/// already among [others], typed by hand or imported from YNAB. The user
/// writes a payment much as they like, so for a patient the name and amount
/// count: within three days, in any account, and possibly several patients
/// in one row with their sum. A pharmacy's payment must match exactly.
Set<String> _recorded(List<Transaction> rows, List<Transaction> others) {
  final open = [
    for (final other in others)
      if (other.payee == _payee &&
          other.inflowCents > 0 &&
          !(other.bankRef ?? '').startsWith('kyz:'))
        other,
  ];
  final left = {for (final other in open) other.id: other.inflowCents};
  int daysApart(Transaction a, Transaction b) =>
      DateTime.utc(a.date.year, a.date.month, a.date.day)
          .difference(DateTime.utc(b.date.year, b.date.month, b.date.day))
          .inDays
          .abs();
  final covered = <String>{};
  // The exact ones first, so that a loose match does not take their row.
  for (final exact in [true, false]) {
    for (final row in rows) {
      if (covered.contains(row.id)) continue;
      final pharmacy = row.memo.startsWith('ΦΑΡΜΑΚΕΙΟ ');
      if (pharmacy && !exact) continue;
      final who = _who(row.memo);
      Transaction? best;
      var bestScore = 0;
      for (final other in open) {
        final days = daysApart(row, other);
        final rest = left[other.id]!;
        if (rest < row.inflowCents || !_names(other.memo, who)) continue;
        final same = days == 0 && other.account == row.account;
        if (exact && !(same && rest == row.inflowCents)) continue;
        if (pharmacy ? !same : days > 3) continue;
        final score = days * 2 + (other.account == row.account ? 0 : 1);
        if (best == null || score < bestScore) {
          best = other;
          bestScore = score;
        }
      }
      if (best == null) continue;
      left[best.id] = left[best.id]! - row.inflowCents;
      covered.add(row.id);
    }
  }
  return covered;
}

/// The generated rows of [current] that a YNAB import [imported] does not
/// have, so that the import keeps them.
List<Transaction> kyzRowsToKeep(
  List<Transaction> current,
  List<Transaction> imported,
) {
  // The rows of one payment (the loan pharmacy's three) stand or fall with
  // their income row.
  String group(Transaction t) => '${t.bankRef}|${t.memo}|${_day(t.date)}';
  final generated = [
    for (final row in current)
      if ((row.bankRef ?? '').startsWith('kyz:')) row,
  ];
  final income = [
    for (final row in generated)
      if (row.payee == _payee) row,
  ];
  final covered = _recorded(income, imported);
  final gone = {
    for (final row in income)
      if (covered.contains(row.id)) group(row),
  };
  return [
    for (final row in generated)
      if (!gone.contains(group(row))) row,
  ];
}

/// The changes to make for [entries].
typedef KyzPlan = ({
  List<Transaction> added,
  Map<Transaction, Transaction> updated,
  List<Transaction> removed,
});

/// Compares [entries] with the transactions here. [deletedIds] are rows
/// deleted on purpose, which are not brought back.
KyzPlan planKyzImport({
  required List<KyzEntry> entries,
  required List<Transaction> existing,
  required Set<String> deletedIds,
  required DateTime since,
}) {
  final byId = {for (final item in existing) item.id: item};
  final fresh = [
    for (final entry in entries)
      if (byId[entry.rows.first.id] == null &&
          entry.cents > 0 &&
          !entry.date.isBefore(since) &&
          !deletedIds.contains(entry.rows.first.id))
        entry,
  ];
  final recorded = _recorded([
    for (final entry in fresh) entry.rows.first,
  ], existing);
  final added = <Transaction>[];
  final updated = <Transaction, Transaction>{};
  final removed = <Transaction>[];
  for (final entry in entries) {
    final primary = entry.rows.first;
    final current = byId[primary.id];
    if (current == null) continue;
    final stored = (current.bankRef ?? '').split(':');
    if (stored.length != 4 || stored.first != 'kyz') continue;
    final storedModified = int.tryParse(stored[1]) ?? 0;
    final storedCents = int.tryParse(stored[2]) ?? 0;
    // An older copy of the visit (the other computer has not caught up).
    if (entry.modified < storedModified) continue;
    final rows = [for (final row in entry.rows) ?byId[row.id]];
    if (rows.any((row) => row.cleared == 'Reconciled')) continue;
    if (entry.cents <= 0) {
      if (entry.modified > storedModified) removed.addAll(rows);
      continue;
    }
    final content = primary.bankRef!.split(':').last;
    if (entry.cents == storedCents && content == stored[3]) continue;
    // Of one version of the visits, the larger sum is the complete one.
    if (entry.modified == storedModified && entry.cents < storedCents) continue;
    for (final row in entry.rows) {
      final old = byId[row.id];
      if (old == null) continue;
      updated[old] = old.copyWith(
        account: row.account,
        date: row.date,
        payee: row.payee,
        memo: row.memo,
        outflowCents: row.outflowCents,
        inflowCents: row.inflowCents,
        bankRef: row.bankRef,
      );
    }
  }
  for (final entry in fresh) {
    if (!recorded.contains(entry.rows.first.id)) added.addAll(entry.rows);
  }
  return (added: added, updated: updated, removed: removed);
}
