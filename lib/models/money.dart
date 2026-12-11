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

/// Rescales signed amounts (e.g. a split's parts, outflow positive and
/// inflow negative) so that their sum has the size [totalCents], in the
/// direction the sum had; each part keeps its share and its direction.
///
/// Parts that cancel out (sum zero) are scaled by size instead, so that the
/// sizes add up to [totalCents].
List<int> rescaleSignedCents(List<int> signed, int totalCents) {
  final sum = signed.fold<int>(0, (total, value) => total + value);
  if (sum == 0) {
    final sizes = allocateCents(totalCents, [
      for (final value in signed) value.abs(),
    ]);
    return [
      for (var index = 0; index < signed.length; index++)
        signed[index] < 0 ? -sizes[index] : sizes[index],
    ];
  }
  return allocateCents(sum > 0 ? totalCents : -totalCents, signed);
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
