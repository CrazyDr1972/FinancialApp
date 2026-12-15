/// Target allocation (stocks / bonds) and the growth projection of the
/// investments page. Pure arithmetic in euros; every figure is an assumption,
/// not a forecast.
library;

import 'dart:math' as math;

enum AssetClass { stocks, bonds }

/// Guesses the class from the fund's name: bonds when it says so, else
/// stocks. The user can change it per security.
AssetClass assetClassOf(String name) {
  final upper = name.toUpperCase();
  const words = [
    'BOND',
    'TREASURY',
    'GOVERNMENT',
    'GOVT',
    'AGGREGATE',
    'ΟΜΟΛ',
    'FIXED INCOME',
  ];
  return words.any(upper.contains) ? AssetClass.bonds : AssetClass.stocks;
}

/// The assumptions behind a projection. Returns are yearly, in percent.
class ProjectionPlan {
  const ProjectionPlan({
    this.stockShare = 65,
    this.monthly = 500,
    this.years = 15,
    this.stockReturn = 6.5,
    this.bondReturn = 2.5,
    this.inflation = 2,
  });

  /// Percent of the portfolio in stocks (0–100).
  final double stockShare;

  /// Euros put in at the end of every month, split as the target says.
  final double monthly;
  final int years;
  final double stockReturn;
  final double bondReturn;
  final double inflation;

  /// The yearly return of the mix, in percent.
  double get mixReturn =>
      (stockShare * stockReturn + (100 - stockShare) * bondReturn) / 100;

  ProjectionPlan copyWith({
    double? stockShare,
    double? monthly,
    int? years,
    double? stockReturn,
    double? bondReturn,
    double? inflation,
  }) => ProjectionPlan(
    stockShare: stockShare ?? this.stockShare,
    monthly: monthly ?? this.monthly,
    years: years ?? this.years,
    stockReturn: stockReturn ?? this.stockReturn,
    bondReturn: bondReturn ?? this.bondReturn,
    inflation: inflation ?? this.inflation,
  );

  Map<String, Object> toJson() => {
    'stockShare': stockShare,
    'monthly': monthly,
    'years': years,
    'stockReturn': stockReturn,
    'bondReturn': bondReturn,
    'inflation': inflation,
  };

  static ProjectionPlan fromJson(Map<String, dynamic> json) {
    const defaults = ProjectionPlan();
    double number(String key, double fallback) =>
        (json[key] as num?)?.toDouble() ?? fallback;
    return ProjectionPlan(
      stockShare: number('stockShare', defaults.stockShare).clamp(0, 100),
      monthly: number('monthly', defaults.monthly).clamp(0, 1e6),
      years: ((json['years'] as num?)?.toInt() ?? defaults.years).clamp(1, 60),
      stockReturn: number('stockReturn', defaults.stockReturn),
      bondReturn: number('bondReturn', defaults.bondReturn),
      inflation: number('inflation', defaults.inflation),
    );
  }
}

/// One value per year, from now (index 0) to the end.
class Projection {
  const Projection({required this.values, required this.deposited});

  /// What the portfolio is worth at the end of each year.
  final List<double> values;

  /// What was put in by then, the starting value included.
  final List<double> deposited;

  double get last => values.last;
  double get gain => values.last - deposited.last;
}

/// Grows [start] with [monthly] added at every month's end at a yearly
/// [returnPercent] (compounded monthly from the equivalent rate), for
/// [years] years.
Projection project({
  required double start,
  required double monthly,
  required int years,
  required double returnPercent,
}) {
  final rate = returnPercent / 100;
  final base = 1 + rate;
  // A return of -100% or worse would end everything; keep the maths sane.
  final m = base <= 0 ? -1.0 : math.pow(base, 1 / 12).toDouble() - 1;
  var value = start;
  final values = [start];
  final deposited = [start];
  for (var month = 1; month <= years * 12; month++) {
    value = value * (1 + m) + monthly;
    if (month % 12 == 0) {
      values.add(value);
      deposited.add(start + monthly * month);
    }
  }
  return Projection(values: values, deposited: deposited);
}

/// [euros] at the end of [years] years in today's money.
double inTodaysMoney(double euros, double inflationPercent, int years) =>
    euros / math.pow(1 + inflationPercent / 100, years);

/// How far the holdings are from the target, and what to buy.
class AllocationGap {
  const AllocationGap({
    required this.stocks,
    required this.bonds,
    required this.targetStockShare,
  });

  final double stocks;
  final double bonds;

  /// Percent.
  final double targetStockShare;

  double get total => stocks + bonds;

  /// Percent of the value that is stocks, or null for an empty portfolio.
  double? get stockShare => total <= 0 ? null : stocks / total * 100;

  /// Euros of bonds missing for the target (negative when there are too
  /// many), selling nothing: what must be added to bonds if the stocks stay.
  double get bondsToAdd {
    final share = targetStockShare / 100;
    if (share <= 0) return 0;
    return stocks * (1 - share) / share - bonds;
  }

  /// Euros of stocks missing for the target if the bonds stay (negative
  /// when there are too many).
  double get stocksToAdd {
    final share = targetStockShare / 100;
    if (share >= 1) return 0;
    return bonds * share / (1 - share) - stocks;
  }

  /// Months of [monthly] euros, all spent on the lacking side, until the
  /// target is reached; null when [monthly] is not positive, 0 when there is
  /// nothing to add.
  int? monthsToTarget(double monthly) {
    if (total <= 0) return 0;
    final needed = bondsToAdd > 0
        ? bondsToAdd
        : stocksToAdd > 0
        ? stocksToAdd
        : 0.0;
    if (needed < 1) return 0;
    if (monthly <= 0) return null;
    return (needed / monthly).ceil();
  }
}
