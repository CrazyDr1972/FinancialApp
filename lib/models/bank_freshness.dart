import 'account_type.dart';
import 'transaction.dart';

/// After this many days without news from the bank an account is marked.
const bankStaleDays = 40;

/// The setting under which an account's date of bank data is stored.
const bankDateKeyPrefix = 'bank-update:';

/// `yyyy-MM-dd`, as stored.
String bankDateText(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// How far a bank file goes: the end of the period it names, else its latest
/// movement ([latest]); never after [today].
DateTime bankFileDate(String text, DateTime latest, DateTime today) {
  final period = RegExp(
    r'Περίοδος:\s*\d{2}/\d{2}/\d{4}\s*-\s*(\d{2})/(\d{2})/(\d{4})',
  ).firstMatch(text);
  final date = period == null
      ? latest
      : DateTime(
          int.parse(period.group(3)!),
          int.parse(period.group(2)!),
          int.parse(period.group(1)!),
        );
  return date.isAfter(today) ? today : date;
}

/// Whether the account is one at a bank (by its name), not cash or a loan.
bool isBankAccount(String account) {
  final name = account.toLowerCase();
  return const [
    'πειραι',
    'εθνικ',
    'alpha',
    'viva',
    'revolut',
  ].any(name.contains);
}

/// The accounts to mark: those whose bank data is older than [bankStaleDays]
/// days (with its date), and bank accounts that never had any (null). A date
/// is the stored one ([settings]) or that of a row the bank numbered (not one
/// of KYZ's). Inactive accounts are not marked.
Map<String, DateTime?> staleBankAccounts(
  Iterable<Transaction> transactions,
  Map<String, String> settings,
  DateTime today,
) {
  final last = <String, DateTime>{};
  void seen(String account, DateTime date) {
    final known = last[account];
    if (known == null || date.isAfter(known)) last[account] = date;
  }

  settings.forEach((key, value) {
    final date = DateTime.tryParse(value);
    if (key.startsWith(bankDateKeyPrefix) && date != null) {
      seen(key.substring(bankDateKeyPrefix.length), date);
    }
  });
  for (final t in transactions) {
    final ref = t.bankRef;
    if (ref != null && !ref.startsWith('kyz') && !t.date.isAfter(today)) {
      seen(t.account, t.date);
    }
  }
  final day = DateTime.utc(today.year, today.month, today.day);
  return {
    for (final t in transactions)
      if (!last.containsKey(t.account) &&
          isBankAccount(t.account) &&
          classifyAccount(t.account) != AccountType.inactive)
        t.account: null,
    for (final entry in last.entries)
      if (classifyAccount(entry.key) != AccountType.inactive &&
          day
                  .difference(
                    DateTime.utc(
                      entry.value.year,
                      entry.value.month,
                      entry.value.day,
                    ),
                  )
                  .inDays >
              bankStaleDays)
        entry.key: entry.value,
  };
}
