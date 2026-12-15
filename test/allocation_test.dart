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
}
