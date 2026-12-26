import 'dart:math' as math;

/// The transaction grid's columns (by index) squeezed into [room], so that
/// none is lost past the right edge: first the text columns give way, then
/// date, amounts and status, and in a very narrow window all of them.
///
/// The flag and image columns (0 and 1) keep their width, [skipped] columns
/// are not shown, and [keep] (the one being resized) gives way last.
List<double> fitColumns(
  List<double> widths,
  double room, {
  Set<int> skipped = const {},
  int? keep,
}) {
  const minimum = <int, double>{
    2: 90, 3: 80, 4: 80, 5: 80, 6: 80, 7: 80, 8: 60, 9: 80, //
  };
  final result = [...widths];
  final shown = [
    for (var index = 0; index < widths.length; index++)
      if (!skipped.contains(index)) index,
  ];
  var excess = shown.fold(0.0, (sum, index) => sum + widths[index]) - room;

  void shrink(Iterable<int> columns, double Function(int) floor) {
    if (excess <= 0) return;
    final spare = {
      for (final index in columns)
        if (shown.contains(index))
          index: math.max(0.0, result[index] - floor(index)),
    };
    final total = spare.values.fold(0.0, (sum, value) => sum + value);
    if (total <= 0) return;
    final taken = math.min(excess, total);
    for (final entry in spare.entries) {
      result[entry.key] -= taken * entry.value / total;
    }
    excess -= taken;
  }

  double usual(int index) => minimum[index]!;
  shrink([3, 4, 5, 9].where((index) => index != keep), usual);
  shrink([2, 6, 7, 8].where((index) => index != keep), usual);
  if (keep != null && keep >= 2) shrink([keep], usual);
  shrink(shown.where((index) => index >= 2), (_) => 0);
  return result;
}
