import 'package:financial_app/models/allocation.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic figures only.
void main() {
  test('bond funds are told from their names', () {
    expect(assetClassOf('SOME GLOBAL AGGREGATE BOND UCITS'), AssetClass.bonds);
    expect(assetClassOf('Euro Government Bond ETF'), AssetClass.bonds);
    expect(assetClassOf('SOME ALL-WORLD UCITS ETF'), AssetClass.stocks);
  });

  test('projection matches the annuity formula', () {
    final result = project(
      start: 10000,
      monthly: 500,
      years: 15,
      returnPercent: 5,
    );
    expect(result.values.length, 16);
    expect(result.deposited.last, 10000 + 500 * 180);
    // 10000 * 1.05^15 + 500 * ((1+m)^180 - 1) / m, m = 1.05^(1/12) - 1.
    expect(result.last, closeTo(10000 * 2.078928 + 500 * 264.87, 50));
    expect(result.gain, closeTo(result.last - result.deposited.last, 1e-9));
  });

  test('zero return only adds the deposits', () {
    final result = project(
      start: 1000,
      monthly: 100,
      years: 2,
      returnPercent: 0,
    );
    expect(result.last, closeTo(3400, 1e-6));
  });

  test('inflation lowers the value', () {
    expect(inTodaysMoney(1000, 0, 10), 1000);
    expect(inTodaysMoney(1000, 2, 15), closeTo(743, 1));
  });

  test('gap to the target and the months to close it', () {
    const gap = AllocationGap(stocks: 9000, bonds: 1000, targetStockShare: 70);
    expect(gap.stockShare, closeTo(90, 1e-9));
    // 9000 stocks need 3857 bonds at 70/30.
    expect(gap.bondsToAdd, closeTo(2857.14, 0.01));
    expect(gap.stocksToAdd, lessThan(0));
    expect(gap.monthsToTarget(500), 6);
    expect(gap.monthsToTarget(0), isNull);
    const done = AllocationGap(stocks: 70, bonds: 30, targetStockShare: 70);
    expect(done.monthsToTarget(500), 0);
  });

  test('plan survives a round trip and bad numbers', () {
    const plan = ProjectionPlan(stockShare: 60, monthly: 300, years: 10);
    final back = ProjectionPlan.fromJson(plan.toJson());
    expect(back.stockShare, 60);
    expect(back.monthly, 300);
    expect(back.years, 10);
    expect(ProjectionPlan.fromJson({'years': 500}).years, 60);
  });
  group('fixed path', () {
    final path = FixedPath(
      date: DateTime(2027, 1, 15),
      start: 10000,
      monthly: 500,
      returnPercent: 6,
      years: 15,
    );

    test('has a fixed end date and matches the projection', () {
      expect(path.end, DateTime(2042, 1, 15));
      final projected = project(
        start: 10000,
        monthly: 500,
        years: 15,
        returnPercent: 6,
      );
      expect(path.valueAt(0), 10000);
      expect(path.valueAt(15 * 12), closeTo(projected.last, 0.001));
      expect(path.valueAt(15 * 12 + 40), path.valueAt(15 * 12));
    });

    test('months between two dates are whole months', () {
      expect(monthsBetween(DateTime(2027, 1, 15), DateTime(2027, 2, 14)), 0);
      expect(monthsBetween(DateTime(2027, 1, 15), DateTime(2027, 2, 15)), 1);
      expect(monthsBetween(DateTime(2027, 1, 15), DateTime(2028, 3, 20)), 14);
      expect(monthsBetween(DateTime(2027, 5, 1), DateTime(2027, 1, 1)), 0);
    });

    test('a projection of months ends exactly at the last month', () {
      final shorter = projectMonths(
        start: 1000,
        monthly: 100,
        months: 30,
        returnPercent: 5,
      );
      expect(shorter.months, [0, 12, 24, 30]);
      expect(shorter.values, hasLength(4));
      expect(shorter.deposited.last, 4000);
    });

    test('is kept in the plan and survives bad data', () {
      final plan = const ProjectionPlan().copyWith(baseline: path);
      final back = ProjectionPlan.fromJson(plan.toJson());
      expect(back.baseline!.date, DateTime(2027, 1, 15));
      expect(back.baseline!.start, 10000);
      expect(back.copyWith(clearBaseline: true).baseline, isNull);
      expect(ProjectionPlan.fromJson({'baseline': 'x'}).baseline, isNull);
      expect(
        ProjectionPlan.fromJson({
          'baseline': {'date': 'nope', 'start': 1},
        }).baseline,
        isNull,
      );
    });
  });
  group('purchase plan', () {
    BuyCandidate fund(
      String isin,
      double value,
      double? price, {
      AssetClass kind = AssetClass.stocks,
      bool allowed = true,
    }) => BuyCandidate(
      isin: isin,
      name: isin,
      assetClass: kind,
      value: value,
      price: price,
      allowed: allowed,
    );

    test('everything goes to stocks when the mix is on target', () {
      final plan = planPurchase(
        amount: 500,
        targetStockShare: 90,
        candidates: [
          fund('A', 9000, 100),
          fund('B', 1000, 50, kind: AssetClass.bonds),
        ],
      );
      expect(plan.bondBudget, closeTo(50, 1e-9));
      expect(plan.stockBudget, closeTo(450, 1e-9));
    });

    test('a missing class is filled first and nothing is sold', () {
      final plan = planPurchase(
        amount: 500,
        targetStockShare: 50,
        candidates: [
          fund('A', 3000, 100),
          fund('B', 1000, 100, kind: AssetClass.bonds),
        ],
      );
      expect(plan.bondBudget, 500);
      expect(plan.stockBudget, 0);
      expect(plan.lines.single.isin, 'B');
      expect(plan.lines.single.shares, 5);
      expect(plan.leftover, closeTo(0, 1e-9));
    });

    test('only whole units are bought, spread over the lowest fund', () {
      final plan = planPurchase(
        amount: 500,
        targetStockShare: 100,
        candidates: [fund('A', 1000, 100), fund('B', 800, 100)],
      );
      expect({for (final l in plan.lines) l.isin: l.shares}, {'A': 2, 'B': 3});
      expect(plan.spent, 500);
      final odd = planPurchase(
        amount: 250,
        targetStockShare: 100,
        candidates: [fund('A', 1000, 120)],
      );
      expect(odd.lines.single.shares, 2);
      expect(odd.leftover, closeTo(10, 1e-9));
    });

    test('funds that are not bought or have no price are skipped', () {
      final plan = planPurchase(
        amount: 300,
        targetStockShare: 100,
        candidates: [
          fund('US', 100, 50, allowed: false),
          fund('NOPRICE', 100, null),
          fund('OK', 5000, 100),
        ],
      );
      expect(plan.lines.map((l) => l.isin), ['OK']);
    });

    test('money for a class without a fund is reported, not moved', () {
      final plan = planPurchase(
        amount: 500,
        targetStockShare: 80,
        candidates: [
          fund('A', 1000, 100),
          fund('BOND', 0, 100, kind: AssetClass.bonds, allowed: false),
        ],
      );
      expect(plan.unplaced, closeTo(plan.bondBudget, 1e-9));
      expect(plan.unplaced, greaterThan(0));
      expect(plan.lines.every((l) => l.isin == 'A'), isTrue);
    });
  });
}
