import 'package:financial_app/models/column_fit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const widths = <double>[34, 34, 120, 220, 180, 220, 110, 110, 90, 170];
  double shown(List<double> list, [Set<int> skipped = const {}]) => [
    for (var i = 0; i < list.length; i++)
      if (!skipped.contains(i)) list[i],
  ].fold(0, (sum, width) => sum + width);

  test('columns that fit are left alone', () {
    expect(fitColumns(widths, 2000), widths);
  });

  test('text columns give way first', () {
    final fitted = fitColumns(widths, shown(widths) - 100);
    expect(shown(fitted), closeTo(shown(widths) - 100, 0.001));
    for (final index in [0, 1, 2, 6, 7, 8]) {
      expect(fitted[index], widths[index]);
    }
    expect(fitted[5], lessThan(widths[5]));
  });

  test('every shown column stays in a narrow window', () {
    final fitted = fitColumns(widths, 500, skipped: {5});
    expect(shown(fitted, {5}), closeTo(500, 0.001));
    expect(fitted.every((width) => width > 0), isTrue);
    expect(fitted[5], widths[5]);
  });

  test('the resized column keeps its width, the others give way', () {
    final wider = [...widths]..[3] = 320;
    final fitted = fitColumns(wider, shown(widths), keep: 3);
    expect(fitted[3], 320);
    expect(shown(fitted), closeTo(shown(widths), 0.001));
  });
}
