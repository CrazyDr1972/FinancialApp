/// Category targets and YNAB's Auto-Assign rules on top of [computeBudget].
library;

import 'dart:math' as math;

import 'budget.dart';

enum TargetCadence {
  /// Every month.
  monthly,

  /// By a month, again every year.
  yearly,

  /// By a month, once.
  once,
}

/// What a category should get.
class CategoryTarget {
  const CategoryTarget({
    required this.amountCents,
    this.cadence = TargetCadence.monthly,
    this.refill = true,
    this.due,
  });

  final int amountCents;
  final TargetCadence cadence;

  /// True: what was left over counts towards the amount ("refill up to").
  /// False: the amount is given on top of it ("set aside another").
  final bool refill;

  /// The month (first day) the amount is needed by; null when monthly.
  final DateTime? due;

  /// The month the target asks for [month] to reach, or null when it no
  /// longer asks for anything.
  DateTime? dueFor(DateTime month) {
    final due = this.due;
    if (cadence == TargetCadence.monthly || due == null) return month;
    if (cadence == TargetCadence.once) {
      return month.isAfter(due) ? null : due;
    }
    final same = DateTime(month.year, due.month);
    return same.isBefore(month) ? DateTime(month.year + 1, due.month) : same;
  }

  @override
  bool operator ==(Object other) =>
      other is CategoryTarget &&
      other.amountCents == amountCents &&
      other.cadence == cadence &&
      other.refill == refill &&
      other.due == due;

  @override
  int get hashCode => Object.hash(amountCents, cadence, refill, due);
}

/// Where a target stands in one month.
class TargetProgress {
  const TargetProgress({
    required this.due,
    required this.funded,
    required this.share,
    required this.missing,
  });

  /// The month the whole amount is needed by.
  final DateTime due;

  /// What counts towards the amount so far, this month's assigned included.
  final int funded;

  /// What the target asks of this month.
  final int share;

  /// The part of [share] not yet assigned.
  final int missing;
}

int _monthsBetween(DateTime from, DateTime to) =>
    (to.year - from.year) * 12 + to.month - from.month;

/// The progress of [target] for [label] in the month of [snapshot], or null
/// when the month has no budget or the target asks nothing of it.
TargetProgress? targetProgress(
  CategoryTarget target,
  String label, {
  required DateTime month,
  required BudgetSnapshot snapshot,
  Map<DateTime, Map<String, int>> assigned = const {},
  DateTime? start,
}) {
  if (!snapshot.budgeted) return null;
  final due = target.dueFor(month);
  if (due == null) return null;
  final first = start ?? budgetStart;
  var from = switch (target.cadence) {
    TargetCadence.monthly => month,
    TargetCadence.yearly => DateTime(due.year, due.month - 11),
    TargetCadence.once => first,
  };
  if (from.isBefore(first)) from = first;

  // What was there before this month: the left over at the start of the
  // period (when refilling) and what the period's months were given.
  var before = target.refill ? (snapshot.carried[from]?[label] ?? 0) : 0;
  for (
    var current = from;
    current.isBefore(month);
    current = DateTime(current.year, current.month + 1)
  ) {
    before += assigned[current]?[label] ?? 0;
  }
  final months = _monthsBetween(month, due) + 1;
  final left = math.max(0, target.amountCents - before);
  final share = (left + months - 1) ~/ months;
  final given = snapshot.categories[label]?.assigned ?? 0;
  return TargetProgress(
    due: due,
    funded: before + given,
    share: share,
    missing: math.max(0, share - given),
  );
}

/// What [label] still needs this month: what its target asks or what it
/// overspent, whichever is more.
int underfundedCents(
  String label, {
  required DateTime month,
  required BudgetSnapshot snapshot,
  Map<String, CategoryTarget> targets = const {},
  Map<DateTime, Map<String, int>> assigned = const {},
  DateTime? start,
}) {
  if (!snapshot.budgeted) return 0;
  final overspent = math.max(0, -(snapshot.categories[label]?.available ?? 0));
  final target = targets[label];
  if (target == null) return overspent;
  final progress = targetProgress(
    target,
    label,
    month: month,
    snapshot: snapshot,
    assigned: assigned,
    start: start,
  );
  return math.max(overspent, progress?.missing ?? 0);
}

enum AutoAssign {
  underfunded,
  assignedLastMonth,
  spentLastMonth,
  averageAssigned,
  averageSpent,
  resetAvailable,
  resetAssigned,
}

/// What an [AutoAssign] choice would do: the figure shown next to it and the
/// new assigned amounts of the categories it changes.
typedef AutoAssignPlan = ({int figure, Map<String, int> amounts});

bool _isCardPayment(String label) => label.startsWith('$cardPaymentGroup:');

/// Rounded half up; never negative (nothing is assigned for net refunds).
int _average(List<int> values) {
  final sum = values.fold<int>(0, (a, b) => a + b);
  if (sum <= 0) return 0;
  return (sum * 2 + values.length) ~/ (values.length * 2);
}

/// The average of [value] over up to 12 months before [month], starting at
/// the first of them that has one.
int _pastAverage(DateTime month, int Function(DateTime month) value) {
  final values = <int>[];
  for (var back = 12; back > 0; back--) {
    final amount = value(DateTime(month.year, month.month - back));
    if (values.isNotEmpty || amount != 0) values.add(amount);
  }
  return values.isEmpty ? 0 : _average(values);
}

/// What [kind] would assign to [labels] in [month]. [recompute] gives the
/// budget with the month's amounts changed: covering a purchase made by card
/// also funds the card's payment category, which must not be given twice.
AutoAssignPlan autoAssign(
  AutoAssign kind,
  Iterable<String> labels, {
  required DateTime month,
  required BudgetSnapshot snapshot,
  required BudgetSnapshot Function(Map<String, int> amounts) recompute,
  Map<String, CategoryTarget> targets = const {},
  Map<DateTime, Map<String, int>> assigned = const {},
  DateTime? start,
}) {
  var figure = 0;
  final amounts = <String, int>{};
  int givenTo(String label) => snapshot.categories[label]?.assigned ?? 0;
  void set(String label, int cents) {
    if (cents != givenTo(label)) amounts[label] = cents;
  }

  if (kind == AutoAssign.underfunded) {
    void cover(String label, BudgetSnapshot of) {
      final need = underfundedCents(
        label,
        month: month,
        snapshot: of,
        targets: targets,
        assigned: assigned,
        start: start,
      );
      figure += need;
      set(label, givenTo(label) + need);
    }

    for (final label in labels) {
      if (!_isCardPayment(label)) cover(label, snapshot);
    }
    final cards = labels.where(_isCardPayment).toList();
    if (cards.isNotEmpty) {
      final after = amounts.isEmpty ? snapshot : recompute(amounts);
      for (final label in cards) {
        cover(label, after);
      }
    }
    return (figure: figure, amounts: amounts);
  }

  final previous = DateTime(month.year, month.month - 1);
  int spentIn(DateTime of, String label) =>
      -(snapshot.history[of]?[label] ?? 0);
  for (final label in labels) {
    final available = snapshot.categories[label]?.available ?? 0;
    // A payment category's money is not spending of its own.
    final spending =
        kind == AutoAssign.spentLastMonth || kind == AutoAssign.averageSpent;
    if (spending && _isCardPayment(label)) continue;
    final int value;
    switch (kind) {
      case AutoAssign.assignedLastMonth:
        value = assigned[previous]?[label] ?? 0;
        figure += value;
      case AutoAssign.spentLastMonth:
        value = math.max(0, spentIn(previous, label));
        figure += value;
      case AutoAssign.averageAssigned:
        value = _pastAverage(month, (of) => assigned[of]?[label] ?? 0);
        figure += value;
      case AutoAssign.averageSpent:
        value = _pastAverage(month, (of) => spentIn(of, label));
        figure += value;
      case AutoAssign.resetAvailable:
        final surplus = math.max(0, available);
        value = givenTo(label) - surplus;
        figure += surplus;
      case AutoAssign.resetAssigned:
        value = 0;
        figure += givenTo(label);
      case AutoAssign.underfunded:
        continue;
    }
    set(label, value);
  }
  return (figure: figure, amounts: amounts);
}
