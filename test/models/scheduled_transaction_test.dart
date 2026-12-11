import 'package:financial_app/models/scheduled_transaction.dart';
import 'package:flutter_test/flutter_test.dart';

ScheduledTransaction scheduled(Frequency frequency, DateTime date) =>
    ScheduledTransaction(
      account: 'Πορτοφόλι',
      payee: 'ΔΕΗ',
      category: 'Λογαριασμοί',
      categoryGroup: 'Πάγια',
      memo: '',
      outflowCents: 5000,
      inflowCents: 0,
      flag: '',
      frequency: frequency,
      nextDate: date,
    );

void main() {
  test('weekly frequencies move by days across month ends', () {
    expect(
      scheduled(
        Frequency.weekly,
        DateTime(2026, 12, 28),
      ).following(DateTime(2026, 12, 28)),
      DateTime(2027, 1, 4),
    );
    expect(
      scheduled(
        Frequency.everyTwoWeeks,
        DateTime(2026, 2, 20),
      ).advanced()!.nextDate,
      DateTime(2026, 3, 6),
    );
  });

  test('monthly keeps to its day, clamped to short months', () {
    var item = scheduled(Frequency.monthly, DateTime(2026, 1, 31));
    final seen = <DateTime>[];
    for (var i = 0; i < 4; i++) {
      item = item.advanced()!;
      seen.add(item.nextDate);
    }
    expect(seen, [
      DateTime(2026, 2, 28),
      DateTime(2026, 3, 31),
      DateTime(2026, 4, 30),
      DateTime(2026, 5, 31),
    ]);
  });

  test('every 2 and 3 months and yearly', () {
    expect(
      scheduled(
        Frequency.everyTwoMonths,
        DateTime(2026, 11, 15),
      ).advanced()!.nextDate,
      DateTime(2027, 1, 15),
    );
    expect(
      scheduled(
        Frequency.everyThreeMonths,
        DateTime(2026, 11, 30),
      ).advanced()!.nextDate,
      DateTime(2027, 2, 28),
    );
    expect(
      scheduled(Frequency.yearly, DateTime(2024, 2, 29)).advanced()!.nextDate,
      DateTime(2025, 2, 28),
    );
  });

  test('a one-off has no next date', () {
    expect(scheduled(Frequency.once, DateTime(2026, 5, 1)).advanced(), isNull);
  });

  test('an edited date moves the anchor day', () {
    final item = scheduled(
      Frequency.monthly,
      DateTime(2026, 1, 31),
    ).copyWith(nextDate: DateTime(2026, 3, 10));
    expect(item.advanced()!.nextDate, DateTime(2026, 4, 10));
  });

  test('an occurrence has the same transaction id on every device', () {
    final item = scheduled(Frequency.monthly, DateTime(2026, 1, 5));
    final date = DateTime(2026, 1, 5);
    expect(item.toTransaction(date).id, item.toTransaction(date).id);
    expect(
      item.toTransaction(date).id,
      isNot(item.occurrenceId(date, counterpart: true)),
    );
    expect(
      item.toTransaction(date).id,
      isNot(item.toTransaction(DateTime(2026, 2, 5)).id),
    );
    expect(item.toTransaction(date).cleared, 'Uncleared');
  });
}
