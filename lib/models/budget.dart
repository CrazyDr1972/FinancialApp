/// Envelope budgeting as YNAB does it, computed from the transactions.
///
/// Investments, property, personal loans and unused accounts with nothing
/// categorised are tracking accounts, outside the budget. A category's money left over carries to the next month;
/// overspending does not: what was paid in cash comes out of the next
/// month's Ready to Assign, what was paid by credit card stays as card debt.
/// Spending on a card moves the money that covers it to the card's payment
/// category.
library;

import 'dart:math' as math;

import 'account_type.dart';
import 'money.dart';
import 'transaction.dart';
import 'transfer_pairs.dart';

/// The first month with a budget (a fresh start: nothing carries into it).
final budgetStart = DateTime(2027);

/// The group of income categories: money to be assigned, not spent.
const inflowGroup = 'Inflow';

const cardPaymentGroup = 'Credit Card Payments';

String cardPaymentLabel(String account) => '$cardPaymentGroup: $account';

String categoryLabel(Transaction t) =>
    t.categoryGroup.isEmpty ? t.category : '${t.categoryGroup}: ${t.category}';

/// What the app writes as the category of a transfer (YNAB leaves it empty).
const noCategoryName = 'Category not needed';

bool _isCategorised(Transaction t) =>
    t.category.isNotEmpty && t.category != noCategoryName;

/// The month of [date], at its first day.
DateTime monthOf(DateTime date) => DateTime(date.year, date.month);

class BudgetAccounts {
  const BudgetAccounts({required this.onBudget, required this.cards});

  factory BudgetAccounts.of(Iterable<Transaction> transactions) {
    final onBudget = <String>{};
    for (final t in transactions) {
      switch (classifyAccount(t.account)) {
        case AccountType.liquid || AccountType.creditCard:
          onBudget.add(t.account);
        case AccountType.inactive:
          if (_isCategorised(t)) onBudget.add(t.account);
        case AccountType.investment ||
            AccountType.asset ||
            AccountType.personalDebts:
          break;
      }
    }
    return BudgetAccounts(
      onBudget: onBudget,
      cards: {
        for (final account in onBudget)
          if (classifyAccount(account) == AccountType.creditCard) account,
      },
    );
  }

  final Set<String> onBudget;

  /// The credit cards among [onBudget].
  final Set<String> cards;
}

/// What the transactions of one month do to the budget (all in cents,
/// inflow positive).
class MonthActivity {
  /// Net amount per category label, on any budget account.
  final Map<String, int> categories = {};

  /// The part of [categories] paid by card: label → card → net amount.
  final Map<String, Map<String, int>> byCard = {};

  /// Net money paid to (negative) or taken from each card's payment
  /// category by transfers between it and another budget account.
  final Map<String, int> cardTransfers = {};

  /// Income to be assigned.
  int inflow = 0;

  /// Net amount of budget transactions that have no category and need one.
  int uncategorized = 0;

  void add(Transaction t, BudgetAccounts accounts) {
    if (!accounts.onBudget.contains(t.account)) return;
    final isCard = accounts.cards.contains(t.account);
    if (t.categoryGroup == inflowGroup) {
      inflow += t.netCents;
    } else if (_isCategorised(t)) {
      final label = categoryLabel(t);
      categories[label] = (categories[label] ?? 0) + t.netCents;
      if (isCard) {
        final cards = byCard.putIfAbsent(label, () => {});
        cards[t.account] = (cards[t.account] ?? 0) + t.netCents;
      }
    } else {
      final other = transferTargetOf(t.payee);
      if (other == null) {
        uncategorized += t.netCents;
      } else if (isCard && accounts.onBudget.contains(other)) {
        cardTransfers[t.account] = (cardTransfers[t.account] ?? 0) - t.netCents;
      }
    }
  }
}

class CategoryMonth {
  const CategoryMonth({
    this.assigned = 0,
    this.activity = 0,
    this.available = 0,
    this.cashOverspent = 0,
    this.cardActivity = 0,
  });

  final int assigned;
  final int activity;
  final int available;

  /// The part of a negative [available] that next month's Ready to Assign
  /// pays; the rest is card debt.
  final int cashOverspent;

  /// The part of [activity] done by card.
  final int cardActivity;
}

/// One month of every category that has money or movement. [carried] is what
/// each one had left the month before (never negative).
Map<String, CategoryMonth> budgetMonth({
  required MonthActivity activity,
  Map<String, int> carried = const {},
  Map<String, int> assigned = const {},
}) {
  final result = <String, CategoryMonth>{};
  final toPayment = <String, int>{};
  final labels = {
    ...activity.categories.keys,
    ...carried.keys,
    ...assigned.keys,
  }..removeWhere((label) => label.startsWith('$cardPaymentGroup:'));

  for (final label in labels) {
    final given = assigned[label] ?? 0;
    final before = (carried[label] ?? 0) + given;
    final net = activity.categories[label] ?? 0;
    final cards = activity.byCard[label] ?? const <String, int>{};
    final cardNet = cards.values.fold<int>(0, (a, b) => a + b);
    final funds = before + net - cardNet; // after the cash movements
    final available = before + net;
    result[label] = CategoryMonth(
      assigned: given,
      activity: net,
      available: available,
      cashOverspent: math.min(math.max(0, -available), math.max(0, -funds)),
      cardActivity: cardNet,
    );

    // Refunds go back in full; spending moves only what the category holds.
    final spent = <String>[];
    var refunded = 0;
    for (final entry in cards.entries) {
      if (entry.value < 0) {
        spent.add(entry.key);
      } else {
        refunded += entry.value;
        toPayment[entry.key] = (toPayment[entry.key] ?? 0) - entry.value;
      }
    }
    final amounts = [for (final card in spent) -cards[card]!];
    final total = amounts.fold<int>(0, (a, b) => a + b);
    final covered = math.min(total, math.max(0, funds + refunded));
    final shares = allocateCents(covered, amounts);
    for (var i = 0; i < spent.length; i++) {
      toPayment[spent[i]] = (toPayment[spent[i]] ?? 0) + shares[i];
    }
  }

  final cardLabels = {
    for (final card in {...toPayment.keys, ...activity.cardTransfers.keys})
      cardPaymentLabel(card),
    for (final label in {...carried.keys, ...assigned.keys})
      if (label.startsWith('$cardPaymentGroup:')) label,
  };
  for (final label in cardLabels) {
    final card = label.substring(cardPaymentGroup.length + 2);
    final given = assigned[label] ?? 0;
    final moved = (toPayment[card] ?? 0) + (activity.cardTransfers[card] ?? 0);
    final available = (carried[label] ?? 0) + given + moved;
    result[label] = CategoryMonth(
      assigned: given,
      activity: moved,
      available: available,
      cashOverspent: math.max(0, -available),
    );
  }
  return result;
}

/// The amount typed for a category that now has [current]: a number or a sum
/// (`120+35`), and with a leading `+` an addition to [current]. A comma is the
/// decimal separator; dots group thousands. Null when it is not a number.
int? parseAssignment(String text, int current) {
  final input = text.replaceAll(RegExp(r'[\s€]'), '');
  if (input.isEmpty) return 0;
  if (!RegExp(r'^[+-]?[\d.,]+([+-][\d.,]+)*$').hasMatch(input)) return null;
  var total = input.startsWith('+') ? current : 0;
  for (final match in RegExp(r'([+-]?)([\d.,]+)').allMatches(input)) {
    var number = match.group(2)!;
    if (number.contains(',')) {
      number = number.replaceAll('.', '').replaceAll(',', '.');
    } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(number)) {
      number = number.replaceAll('.', '');
    }
    final value = double.tryParse(number);
    if (value == null) return null;
    total += match.group(1) == '-' ? -toCents(value) : toCents(value);
  }
  return total;
}

/// The budget as it stands in one month.
class BudgetSnapshot {
  const BudgetSnapshot({
    required this.categories,
    required this.readyToAssign,
    required this.uncategorized,
    required this.budgeted,
    required this.cards,
    this.carried = const {},
    this.history = const {},
  });

  final Map<String, CategoryMonth> categories;

  /// What each category had left over at the start of every budgeted month up
  /// to this one.
  final Map<DateTime, Map<String, int>> carried;

  /// The net amount of every category in every month, budgeted or not.
  final Map<DateTime, Map<String, int>> history;
  final int readyToAssign;
  final int uncategorized;

  /// The budget's credit cards, each with a payment category.
  final Set<String> cards;

  /// False for a month before [budgetStart]: only its activity means
  /// something.
  final bool budgeted;
}

/// The transactions behind each category's activity in [month], newest first.
/// A card's payment category gets the card's categorised transactions and its
/// transfers with budget accounts; only the covered part of a purchase moves
/// there, so their sum can differ from its activity.
Map<String, List<Transaction>> budgetTransactions(
  Iterable<Transaction> transactions, {
  required DateTime month,
  required DateTime today,
}) {
  final accounts = BudgetAccounts.of(transactions);
  final target = monthOf(month);
  final end = DateTime(today.year, today.month, today.day + 1);
  final result = <String, List<Transaction>>{};
  void add(String label, Transaction t) =>
      result.putIfAbsent(label, () => []).add(t);
  for (final t in transactions) {
    if (!t.date.isBefore(end) || monthOf(t.date) != target) continue;
    if (!accounts.onBudget.contains(t.account)) continue;
    if (t.categoryGroup == inflowGroup) continue;
    final isCard = accounts.cards.contains(t.account);
    if (_isCategorised(t)) {
      add(categoryLabel(t), t);
      if (isCard) add(cardPaymentLabel(t.account), t);
    } else {
      final other = transferTargetOf(t.payee);
      if (other != null && isCard && accounts.onBudget.contains(other)) {
        add(cardPaymentLabel(t.account), t);
      }
    }
  }
  for (final list in result.values) {
    list.sort((a, b) => b.date.compareTo(a.date));
  }
  return result;
}

/// Every transaction of the category [label], whatever its date. A card's
/// payment category has no transactions of its own: it gets those behind its
/// activity, as in [budgetTransactions].
List<Transaction> categoryTransactions(
  Iterable<Transaction> transactions,
  String label,
) {
  final accounts = BudgetAccounts.of(transactions);
  final card = [
    for (final name in accounts.cards)
      if (cardPaymentLabel(name) == label) name,
  ].firstOrNull;
  bool movesPayment(Transaction t) {
    if (t.account != card || t.categoryGroup == inflowGroup) return false;
    if (_isCategorised(t)) return true;
    final other = transferTargetOf(t.payee);
    return other != null && accounts.onBudget.contains(other);
  }

  return [
    for (final t in transactions)
      if (card == null ? categoryLabel(t) == label : movesPayment(t)) t,
  ];
}

/// The budget of [month]. Transactions dated after [today] do not count yet.
/// [assigned] holds the amounts per month (first day) and category label.
BudgetSnapshot computeBudget(
  Iterable<Transaction> transactions, {
  required DateTime month,
  required DateTime today,
  Map<DateTime, Map<String, int>> assigned = const {},
  DateTime? start,
}) {
  final first = start ?? budgetStart;
  final target = monthOf(month);
  final accounts = BudgetAccounts.of(transactions);
  final end = DateTime(today.year, today.month, today.day + 1);
  final activity = <DateTime, MonthActivity>{};
  // Cash in the budget when it starts: what there is to assign first.
  var ready = 0;
  for (final t in transactions) {
    if (!t.date.isBefore(end)) continue;
    if (t.date.isBefore(first)) {
      if (accounts.onBudget.contains(t.account) &&
          !accounts.cards.contains(t.account)) {
        ready += t.netCents;
      }
    }
    activity.putIfAbsent(monthOf(t.date), MonthActivity.new).add(t, accounts);
  }

  final history = {
    for (final entry in activity.entries) entry.key: entry.value.categories,
  };
  if (target.isBefore(first)) {
    final of = activity[target] ?? MonthActivity();
    return BudgetSnapshot(
      categories: budgetMonth(activity: of),
      readyToAssign: 0,
      uncategorized: of.uncategorized,
      cards: accounts.cards,
      budgeted: false,
      history: history,
    );
  }

  var carried = <String, int>{};
  final carriedIn = <DateTime, Map<String, int>>{};
  var result = <String, CategoryMonth>{};
  var overspent = 0;
  for (
    var current = first;
    !current.isAfter(target);
    current = DateTime(current.year, current.month + 1)
  ) {
    final of = activity[current] ?? MonthActivity();
    ready += of.inflow - overspent;
    carriedIn[current] = carried;
    result = budgetMonth(
      activity: of,
      carried: carried,
      assigned: assigned[current] ?? const {},
    );
    overspent = result.values.fold(0, (sum, c) => sum + c.cashOverspent);
    carried = {
      for (final entry in result.entries)
        if (entry.value.available > 0) entry.key: entry.value.available,
    };
  }
  // Money assigned in any budgeted month, later ones too, is no longer free.
  for (final entry in assigned.entries) {
    if (entry.key.isBefore(first)) continue;
    for (final cents in entry.value.values) {
      ready -= cents;
    }
  }
  return BudgetSnapshot(
    categories: result,
    readyToAssign: ready,
    uncategorized: activity[target]?.uncategorized ?? 0,
    cards: accounts.cards,
    budgeted: true,
    carried: carriedIn,
    history: history,
  );
}
