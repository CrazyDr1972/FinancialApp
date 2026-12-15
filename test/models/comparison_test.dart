import 'package:financial_app/models/comparison.dart';
import 'package:financial_app/models/portfolio.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic prices only.
PriceSeries _series(String currency, Map<int, double> byDay) => PriceSeries(
  currency: currency,
  points: [
    for (final entry in byDay.entries)
      (date: DateTime(2026, 1, entry.key), price: entry.value),
  ],
);

void main() {
  test('paths start at 100 and the worst fall is from the last high', () {
    final result = compareFunds(
      funds: [
        (name: 'A', series: _series('EUR', {1: 10, 2: 12, 3: 9, 4: 11})),
        (name: 'B', series: _series('EUR', {1: 50, 2: 50, 3: 50, 4: 55})),
      ],
      rates: const {},
    )!;
    expect(result.dates, hasLength(4));
    final a = result.funds.first;
    expect(a.values.first, 100);
    expect(a.values.last, closeTo(110, 1e-9));
    expect(a.change, closeTo(0.1, 1e-9));
    expect(a.worstFall, closeTo(9 / 12 - 1, 1e-9));
    expect(result.funds.last.worstFall, 0);
  });

  test('starts from the latest first price when a fund is newer', () {
    final result = compareFunds(
      funds: [
        (name: 'old', series: _series('EUR', {1: 10, 2: 11, 3: 12, 4: 13})),
        (name: 'new', series: _series('EUR', {3: 100, 4: 90})),
      ],
      rates: const {},
    )!;
    expect(result.dates.first, DateTime(2026, 1, 3));
    expect(result.funds.first.values.first, 100);
    expect(result.funds.first.values.last, closeTo(13 / 12 * 100, 1e-9));
    expect(result.funds.last.change, closeTo(-0.1, 1e-9));
  });

  test('prices in another currency are compared in euros', () {
    final result = compareFunds(
      funds: [
        (name: 'usd', series: _series('USD', {1: 100, 2: 100})),
        (name: 'eur', series: _series('EUR', {1: 100, 2: 100})),
      ],
      // The dollar loses a fifth of its value against the euro: 1.0 -> 1.25.
      rates: {
        'EURUSD=X': _series('USD', {1: 1.0, 2: 1.25}),
      },
    )!;
    expect(result.funds.first.change, closeTo(-0.2, 1e-9));
    expect(result.funds.last.change, 0);
  });

  test('fewer than two usable funds give nothing; long lists are thinned', () {
    expect(
      compareFunds(
        funds: [
          (name: 'one', series: _series('EUR', {1: 1, 2: 2})),
        ],
        rates: const {},
      ),
      isNull,
    );
    final long = PriceSeries(
      currency: 'EUR',
      points: [
        for (var i = 0; i < 1000; i++)
          (date: DateTime(2020).add(Duration(days: i)), price: 100.0 + i),
      ],
    );
    final result = compareFunds(
      funds: [(name: 'a', series: long), (name: 'b', series: long)],
      rates: const {},
      maxPoints: 100,
    )!;
    expect(result.dates.length, lessThanOrEqualTo(101));
    expect(result.dates.last, long.points.last.date);
  });
}
