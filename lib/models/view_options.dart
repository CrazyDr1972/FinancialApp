import 'split_groups.dart';
import 'transaction.dart';

/// The periods of the View options of an account; [custom] is the From/To
/// months chosen by hand.
enum DatePreset {
  thisMonth,
  lastMonth,
  latest3Months,
  thisYear,
  lastYear,
  all,
  custom,
}

/// What the account pages show (the View button). A preset stays relative:
/// "this month" is next month's rows once the month changes.
class ViewOptions {
  const ViewOptions({
    this.preset = DatePreset.all,
    this.from,
    this.to,
    this.showReconciled = true,
    this.showBalance = false,
    this.showFlags = true,
    this.showImages = true,
    this.showMemo = true,
  });

  final DatePreset preset;

  /// First and last month of a [DatePreset.custom] period (day 1 of each).
  final DateTime? from;
  final DateTime? to;
  final bool showReconciled;
  final bool showBalance;
  final bool showFlags;
  final bool showImages;
  final bool showMemo;

  ViewOptions copyWith({
    DatePreset? preset,
    DateTime? from,
    DateTime? to,
    bool? showReconciled,
    bool? showBalance,
    bool? showFlags,
    bool? showImages,
    bool? showMemo,
  }) => ViewOptions(
    preset: preset ?? this.preset,
    from: from ?? this.from,
    to: to ?? this.to,
    showReconciled: showReconciled ?? this.showReconciled,
    showBalance: showBalance ?? this.showBalance,
    showFlags: showFlags ?? this.showFlags,
    showImages: showImages ?? this.showImages,
    showMemo: showMemo ?? this.showMemo,
  );

  /// The first and last month shown, as seen on [now]; null for all dates.
  (DateTime, DateTime)? months(DateTime now) {
    final month = DateTime(now.year, now.month);
    DateTime back(int count) => DateTime(now.year, now.month - count);
    return switch (preset) {
      DatePreset.thisMonth => (month, month),
      DatePreset.lastMonth => (back(1), back(1)),
      DatePreset.latest3Months => (back(2), month),
      DatePreset.thisYear => (DateTime(now.year), DateTime(now.year, 12)),
      DatePreset.lastYear => (
        DateTime(now.year - 1),
        DateTime(now.year - 1, 12),
      ),
      DatePreset.all => null,
      DatePreset.custom => (from ?? month, to ?? month),
    };
  }

  bool includesDate(DateTime date, DateTime now) {
    final period = months(now);
    if (period == null) return true;
    final (first, last) = period;
    return !date.isBefore(first) &&
        date.isBefore(DateTime(last.year, last.month + 1));
  }

  /// The rows of [list] to show. A split is kept or hidden as a whole: it is
  /// reconciled only when all its parts are.
  List<Transaction> apply(List<Transaction> list, DateTime now) {
    bool reconciled(Transaction t) => t.cleared.toLowerCase() == 'reconciled';
    final openSplits = {
      if (!showReconciled)
        for (final t in list)
          if (!reconciled(t)) ?splitGroupKey(t),
    };
    return [
      for (final t in list)
        if (includesDate(t.date, now) &&
            (showReconciled ||
                !reconciled(t) ||
                openSplits.contains(splitGroupKey(t))))
          t,
    ];
  }

  Map<String, Object?> toJson() => {
    'preset': preset.name,
    'from': from?.toIso8601String(),
    'to': to?.toIso8601String(),
    'showReconciled': showReconciled,
    'showBalance': showBalance,
    'showFlags': showFlags,
    'showImages': showImages,
    'showMemo': showMemo,
  };

  factory ViewOptions.fromJson(Map<String, Object?> json) => ViewOptions(
    preset: DatePreset.values.asNameMap()[json['preset']] ?? DatePreset.all,
    from: DateTime.tryParse(json['from'] as String? ?? ''),
    to: DateTime.tryParse(json['to'] as String? ?? ''),
    showReconciled: json['showReconciled'] as bool? ?? true,
    showBalance: json['showBalance'] as bool? ?? false,
    showFlags: json['showFlags'] as bool? ?? true,
    showImages: json['showImages'] as bool? ?? true,
    showMemo: json['showMemo'] as bool? ?? true,
  );
}

/// The balance of one account after each of its transactions, by id, in cents.
/// [list] is the whole account. Rows of one date count from the end of the
/// list to its start, matching the newest-first order on screen; the parts of
/// a split share the balance after all of them.
Map<String, int> runningBalances(List<Transaction> list) {
  final groups = <String, List<Transaction>>{};
  for (final t in list) {
    groups.putIfAbsent(splitGroupKey(t) ?? t.id, () => []).add(t);
  }
  final ordered = groups.values.toList().reversed.indexed.toList()
    ..sort((a, b) {
      final byDate = a.$2.first.date.compareTo(b.$2.first.date);
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
  var total = 0;
  final balances = <String, int>{};
  for (final (_, parts) in ordered) {
    total += parts.fold<int>(0, (sum, part) => sum + part.netCents);
    for (final part in parts) {
      balances[part.id] = total;
    }
  }
  return balances;
}
