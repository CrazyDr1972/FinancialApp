final _totalPattern = RegExp(
  r'(Σ[ΥΎ]ΝΟΛΟ\s*:\s*)([-+]?\d+(?:[.,]\d+)?)',
  caseSensitive: false,
);

/// [memo] with its `ΣΥΝΟΛΟ: <amount>` set to [amount]. A total already there,
/// in any case or accent (`Σύνολο: 43.03`), only has its number replaced, in
/// the separator style it used; otherwise the total is appended.
String memoWithTotal(String memo, double amount) {
  final match = _totalPattern.firstMatch(memo);
  if (match != null) {
    final old = match.group(2)!;
    final separator = old.contains('.') && !old.contains(',') ? '.' : ',';
    final text = amount.toStringAsFixed(2).replaceAll('.', separator);
    return memo.replaceRange(
      match.start + match.group(1)!.length,
      match.end,
      text,
    );
  }
  final formatted = amount.toStringAsFixed(2).replaceAll('.', ',');
  final trimmed = memo.trim();
  return trimmed.isEmpty
      ? 'ΣΥΝΟΛΟ: $formatted'
      : '$trimmed - ΣΥΝΟΛΟ: $formatted';
}
