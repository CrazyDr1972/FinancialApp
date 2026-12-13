import 'ids.dart';
import 'transaction.dart';

/// How often a scheduled transaction comes due.
enum Frequency {
  once('Μία φορά'),
  daily('Καθημερινά'),
  weekly('Εβδομαδιαία'),
  everyTwoWeeks('Κάθε 2 εβδομάδες'),
  twiceMonthly('Δύο φορές τον μήνα'),
  everyFourWeeks('Κάθε 4 εβδομάδες'),
  monthly('Μηνιαία'),
  everyTwoMonths('Κάθε 2 μήνες'),
  everyThreeMonths('Κάθε 3 μήνες'),
  everyFourMonths('Κάθε 4 μήνες'),
  twiceYearly('Δύο φορές τον χρόνο'),
  yearly('Ετήσια'),
  everyTwoYears('Κάθε 2 χρόνια');

  const Frequency(this.label);
  final String label;

  /// Months between occurrences, or 0 for the day-based frequencies.
  int get months => switch (this) {
    monthly => 1,
    everyTwoMonths => 2,
    everyThreeMonths => 3,
    everyFourMonths => 4,
    twiceYearly => 6,
    yearly => 12,
    everyTwoYears => 24,
    _ => 0,
  };

  static Frequency parse(String name) => Frequency.values.firstWhere(
    (value) => value.name == name,
    orElse: () => Frequency.once,
  );
}

/// A transaction that is meant to happen on [nextDate] (and then repeat),
/// waiting for the user to enter it. Entering it creates a real
/// [Transaction] and moves [nextDate] on; skipping only moves it on.
///
/// Like [Transaction] it carries account, payee and category *names*, and a
/// transfer is a payee `Transfer : <account>`.
class ScheduledTransaction {
  ScheduledTransaction({
    String? id,
    required this.account,
    required this.payee,
    required this.category,
    required this.categoryGroup,
    required this.memo,
    required this.outflowCents,
    required this.inflowCents,
    required this.flag,
    required this.frequency,
    required this.nextDate,
    int? anchorDay,
  }) : id = id ?? newId(),
       anchorDay = anchorDay ?? nextDate.day;

  final String id;
  final String account;
  final String payee;
  final String category;
  final String categoryGroup;
  final String memo;
  final int outflowCents;
  final int inflowCents;
  final String flag;
  final Frequency frequency;

  /// The next date it is due (date only).
  final DateTime nextDate;

  /// Day of the month the monthly frequencies aim for, so that a series
  /// started on the 31st returns to the 31st after a shorter month.
  final int anchorDay;

  int get netCents => inflowCents - outflowCents;

  /// A split is scheduled as one of these per part, with ids `<group>#<n>`
  /// (so it needs no column of its own). This is the group, or the id itself.
  String get groupId => id.split('#').first;

  /// The ids for the [count] parts of a new scheduled split.
  static List<String> splitIds(int count) {
    final group = newId();
    return [for (var i = 0; i < count; i++) '$group#$i'];
  }

  /// The [Transaction.splitId] of the parts entered for [date]; the same on
  /// every device.
  String occurrenceSplitId(DateTime date) => stableId(
    'scheduled-split\u0000$groupId\u0000'
    '${date.year}-${date.month}-${date.day}',
  );

  /// [items] with the parts of each split together, in their order.
  static Map<String, List<ScheduledTransaction>> groups(
    Iterable<ScheduledTransaction> items,
  ) {
    final groups = <String, List<ScheduledTransaction>>{};
    for (final item in items) {
      groups.putIfAbsent(item.groupId, () => []).add(item);
    }
    int part(ScheduledTransaction item) =>
        int.tryParse(item.id.split('#').last) ?? 0;
    for (final parts in groups.values) {
      parts.sort((a, b) => part(a).compareTo(part(b)));
    }
    return groups;
  }

  /// The date after [date] in this schedule, or null for a one-off.
  DateTime? following(DateTime date) =>
      nextOccurrence(date, frequency, anchorDay);

  /// This schedule moved on to its next date, or null when it is finished.
  ScheduledTransaction? advanced() {
    final next = following(nextDate);
    return next == null ? null : copyWith(nextDate: next, anchorDay: anchorDay);
  }

  /// The id of the transaction made for the occurrence on [date]. It is the
  /// same on every device, so entering one occurrence on two devices before
  /// they sync still gives a single transaction.
  String occurrenceId(DateTime date, {bool counterpart = false}) => stableId(
    'scheduled\u0000$id\u0000${date.year}-${date.month}-${date.day}'
    '${counterpart ? '\u0000counterpart' : ''}',
  );

  /// The real transaction for the occurrence on [date].
  Transaction toTransaction(DateTime date) => Transaction(
    id: occurrenceId(date),
    account: account,
    flag: flag,
    date: date,
    payee: payee,
    category: category,
    categoryGroup: categoryGroup,
    memo: memo,
    outflowCents: outflowCents,
    inflowCents: inflowCents,
    cleared: 'Uncleared',
  );

  ScheduledTransaction copyWith({
    String? account,
    String? payee,
    String? category,
    String? categoryGroup,
    String? memo,
    int? outflowCents,
    int? inflowCents,
    String? flag,
    Frequency? frequency,
    DateTime? nextDate,
    int? anchorDay,
  }) => ScheduledTransaction(
    id: id,
    account: account ?? this.account,
    payee: payee ?? this.payee,
    category: category ?? this.category,
    categoryGroup: categoryGroup ?? this.categoryGroup,
    memo: memo ?? this.memo,
    outflowCents: outflowCents ?? this.outflowCents,
    inflowCents: inflowCents ?? this.inflowCents,
    flag: flag ?? this.flag,
    frequency: frequency ?? this.frequency,
    nextDate: nextDate ?? this.nextDate,
    anchorDay: anchorDay ?? (nextDate?.day ?? this.anchorDay),
  );

  bool hasSameValues(ScheduledTransaction other) =>
      account == other.account &&
      payee == other.payee &&
      category == other.category &&
      categoryGroup == other.categoryGroup &&
      memo == other.memo &&
      outflowCents == other.outflowCents &&
      inflowCents == other.inflowCents &&
      flag == other.flag &&
      frequency == other.frequency &&
      nextDate == other.nextDate &&
      anchorDay == other.anchorDay;

  @override
  bool operator ==(Object other) =>
      other is ScheduledTransaction && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// The date after [date] for [frequency]; null for [Frequency.once].
/// Month-based frequencies keep to [anchorDay], clamped to the month's length.
DateTime? nextOccurrence(DateTime date, Frequency frequency, int anchorDay) {
  switch (frequency) {
    case Frequency.once:
      return null;
    case Frequency.daily:
      return DateTime(date.year, date.month, date.day + 1);
    case Frequency.weekly:
      return DateTime(date.year, date.month, date.day + 7);
    case Frequency.everyTwoWeeks:
      return DateTime(date.year, date.month, date.day + 14);
    case Frequency.everyFourWeeks:
      return DateTime(date.year, date.month, date.day + 28);
    case Frequency.twiceMonthly:
      // The anchor day and the day 15 days apart from it, e.g. 11th & 26th.
      final other = anchorDay > 15 ? anchorDay - 15 : anchorDay + 15;
      final days = [anchorDay, other]..sort();
      for (final day in days) {
        final lastDay = DateTime(date.year, date.month + 1, 0).day;
        final candidate = day < lastDay ? day : lastDay;
        if (candidate > date.day) {
          return DateTime(date.year, date.month, candidate);
        }
      }
      final lastDay = DateTime(date.year, date.month + 2, 0).day;
      return DateTime(
        date.year,
        date.month + 1,
        days.first < lastDay ? days.first : lastDay,
      );
    case Frequency.monthly:
    case Frequency.everyTwoMonths:
    case Frequency.everyThreeMonths:
    case Frequency.everyFourMonths:
    case Frequency.twiceYearly:
    case Frequency.yearly:
    case Frequency.everyTwoYears:
      final index = date.year * 12 + (date.month - 1) + frequency.months;
      final year = index ~/ 12;
      final month = index % 12 + 1;
      final lastDay = DateTime(year, month + 1, 0).day;
      return DateTime(year, month, anchorDay < lastDay ? anchorDay : lastDay);
  }
}
