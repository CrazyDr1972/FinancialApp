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

/// The accounts whose bank data is older than [bankStaleDays] days, with its
/// date. Only accounts that have had a bank file count: by the stored date
/// ([settings]) or by a row the bank numbered (not one of KYZ's).
Map<String, DateTime> staleBankAccounts(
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
