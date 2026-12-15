import 'portfolio.dart';

/// One fund's path in a comparison, as an index that starts at 100.
class ComparedFund {
  const ComparedFund({
    required this.name,
    required this.values,
    required this.worstFall,
  });

  final String name;

  /// 100 on the first date, then the value in euros relative to it.
  final List<double> values;

  /// The deepest fall from a previous high, as a ratio (-0.2 is a fall of
  /// 20%); 0 when the fund never fell.
  final double worstFall;

  /// The change over the period, as a ratio.
  double get change => values.last / 100 - 1;
}

/// Funds over the same dates, starting from the same day.
class FundComparison {
  const FundComparison({required this.dates, required this.funds});

  final List<DateTime> dates;
  final List<ComparedFund> funds;
}

/// Compares [funds] in euros from [from] (or, when it is null or before
/// some fund's first price, from the latest first price). Null when fewer
/// than two funds have usable prices over at least two dates. The dates are
/// those of the fund with the most prices, thinned to [maxPoints].
FundComparison? compareFunds({
  required List<({String name, PriceSeries series})> funds,
  required Map<String, PriceSeries> rates,
  DateTime? from,
  int maxPoints = 250,
}) {
  final usable = [
    for (final fund in funds)
      if (fund.series.points.length >= 2) fund,
  ];
  if (usable.length < 2) return null;
  var start = from ?? usable.first.series.points.first.date;
  for (final fund in usable) {
    final first = fund.series.points.first.date;
    if (first.isAfter(start)) start = first;
  }
  final reference = usable.reduce(
    (a, b) => _countFrom(b.series, start) > _countFrom(a.series, start) ? b : a,
  );
  final all = [
    for (final point in reference.series.points)
      if (!point.date.isBefore(start)) point.date,
  ];
  if (all.length < 2) return null;
  final stride = (all.length / maxPoints).ceil().clamp(1, all.length);
  final dates = [
    for (var i = 0; i < all.length; i += stride) all[i],
    if ((all.length - 1) % stride != 0) all.last,
  ];

  final compared = <ComparedFund>[];
  for (final fund in usable) {
    double? euro(DateTime date) {
      final price = fund.series.at(date);
      return price == null
          ? null
          : inEuro(price, fund.series.currency, rates, date);
    }

    final base = euro(dates.first);
    if (base == null || base == 0) continue;
    final values = <double>[];
    var previous = 100.0;
    for (final date in dates) {
      final value = euro(date);
      previous = value == null ? previous : 100 * value / base;
      values.add(previous);
    }
    var peak = values.first;
    var worst = 0.0;
    for (final value in values) {
      if (value > peak) peak = value;
      final fall = value / peak - 1;
      if (fall < worst) worst = fall;
    }
    compared.add(
      ComparedFund(name: fund.name, values: values, worstFall: worst),
    );
  }
  if (compared.length < 2) return null;
  return FundComparison(dates: dates, funds: compared);
}

int _countFrom(PriceSeries series, DateTime start) =>
    series.points.where((p) => !p.date.isBefore(start)).length;
