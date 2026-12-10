/// Money is stored as integer cents everywhere in the domain model so that
/// sums and comparisons are exact. Convert to `double` only for display.
library;

/// Converts a decimal amount (e.g. parsed user input) to integer cents.
int toCents(double amount) => (amount * 100).round();

/// Converts integer cents to a decimal amount for display/formatting.
double fromCents(int cents) => cents / 100;

/// Splits [totalCents] across parts in proportion to [weights] (all cents).
///
/// The last part absorbs rounding so the result always sums to [totalCents].
/// If every weight is zero, the whole total goes to the last part.
List<int> allocateCents(int totalCents, List<int> weights) {
  if (weights.isEmpty) return const [];
  final weightTotal = weights.fold<int>(0, (sum, value) => sum + value);
  var assigned = 0;
  final result = <int>[];
  for (var index = 0; index < weights.length; index++) {
    final cents = index == weights.length - 1
        ? totalCents - assigned
        : weightTotal == 0
        ? 0
        : (weights[index] * totalCents / weightTotal).round();
    assigned += cents;
    result.add(cents);
  }
  return result;
}

/// Parses a YNAB export amount such as `€1,234.56` into cents.
///
/// YNAB exports use `.` as the decimal separator and `,` for thousands.
/// Blank or unparseable values are treated as zero.
int parseYnabMoneyCents(String value) {
  final normalized = value
      .replaceAll('€', '')
      .replaceAll(' ', '')
      .replaceAll(',', '')
      .trim();
  if (normalized.isEmpty) return 0;
  final parsed = double.tryParse(normalized);
  return parsed == null ? 0 : toCents(parsed);
}
