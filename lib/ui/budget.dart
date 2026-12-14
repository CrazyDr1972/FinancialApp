part of '../main.dart';

const _budgetAmountWidth = 130.0;
const _budgetCompactAmountWidth = 92.0;

/// YNAB's group names that are shown in Greek.
String _budgetGroupTitle(String group) => switch (group) {
  cardPaymentGroup => 'Πληρωμές καρτών',
  _hiddenCategoryGroup => 'Κρυφές κατηγορίες',
  '' => 'Χωρίς ομάδα',
  _ => group,
};

int _budgetGroupRank(String group) => switch (group) {
  cardPaymentGroup => 0,
  _hiddenCategoryGroup => 2,
  _ => 1,
};

/// The budget of one month: what each category was given, what happened in it
/// and what it has left.
class _BudgetPage extends StatelessWidget {
  const _BudgetPage({
    required this.month,
    required this.today,
    required this.snapshot,
    required this.categories,
    required this.collapsed,
    required this.currency,
    required this.onMonth,
    required this.onToggleGroup,
  });

  final DateTime month;
  final DateTime today;
  final BudgetSnapshot snapshot;

  /// The categories offered in the lists.
  final List<String> categories;
  final Set<String> collapsed;
  final NumberFormat currency;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<String> onToggleGroup;

  /// The rows by group. A category that no list offers (hidden) appears only
  /// while it has money or movement.
  Map<String, List<String>> _groups() {
    final labels = {
      for (final label in categories)
        if (_groupOfLabel(label) != inflowGroup) label,
      for (final card in snapshot.cards) cardPaymentLabel(card),
      for (final entry in snapshot.categories.entries)
        if (entry.value.activity != 0 ||
            entry.value.assigned != 0 ||
            entry.value.available != 0)
          entry.key,
    }.toList()..sort();
    final groups = <String, List<String>>{};
    for (final label in labels) {
      groups.putIfAbsent(_groupOfLabel(label), () => []).add(label);
    }
    final names = groups.keys.toList()
      ..sort((a, b) {
        final rank = _budgetGroupRank(a) - _budgetGroupRank(b);
        return rank != 0 ? rank : a.compareTo(b);
      });
    return {for (final name in names) name: groups[name]!};
  }

  String _money(int cents) => currency.format(fromCents(cents));

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < _compactWidth;
    final width = compact ? _budgetCompactAmountWidth : _budgetAmountWidth;
    final budgeted = snapshot.budgeted;
    const empty = CategoryMonth();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PageTitle(
          title: 'Προϋπολογισμός',
          subtitle: 'Τα χρήματά σου σε φακέλους, μήνα με τον μήνα.',
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 24,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Προηγούμενος μήνας',
                  onPressed: () =>
                      onMonth(DateTime(month.year, month.month - 1)),
                  icon: const Icon(Icons.chevron_left),
                ),
                SizedBox(
                  width: 170,
                  child: Text(
                    DateFormat('LLLL yyyy', 'el_GR').format(month),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Επόμενος μήνας',
                  onPressed: () =>
                      onMonth(DateTime(month.year, month.month + 1)),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (budgeted)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: snapshot.readyToAssign < 0
                      ? const Color(0xFFF9D9D4)
                      : const Color(0xFFD5F0DC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Text(
                      _money(snapshot.readyToAssign),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text('Προς ανάθεση'),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (!budgeted)
          Text(
            'Ο προϋπολογισμός ξεκινά τον '
            '${DateFormat('LLLL yyyy', 'el_GR').format(budgetStart)}. '
            'Για τους προηγούμενους μήνες φαίνεται μόνο η κίνηση.',
            style: TextStyle(color: Colors.blueGrey.shade600),
          )
        else if (today.isBefore(budgetStart))
          Text(
            'Το «Προς ανάθεση» δείχνει τα σημερινά υπόλοιπα· οριστικοποιείται '
            'στο τέλος του μήνα πριν την έναρξη.',
            style: TextStyle(color: Colors.blueGrey.shade600),
          ),
        if (snapshot.uncategorized != 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Συναλλαγές χωρίς κατηγορία αυτόν τον μήνα: '
              '${_money(snapshot.uncategorized)}',
              style: const TextStyle(color: Color(0xFFB45309)),
            ),
          ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: EdgeInsets.all(compact ? 8 : 16),
            child: Column(
              children: [
                _line(
                  width: width,
                  compact: compact,
                  name: const Text('Κατηγορία', style: _headerStyle),
                  assigned: const Text('Ανατεθέν', style: _headerStyle),
                  activity: const Text('Κίνηση', style: _headerStyle),
                  available: const Text('Διαθέσιμο', style: _headerStyle),
                ),
                const Divider(),
                for (final group in _groups().entries) ...[
                  _groupRow(group.key, group.value, width, compact),
                  if (!collapsed.contains(group.key))
                    for (final label in group.value)
                      _categoryRow(
                        label,
                        snapshot.categories[label] ?? empty,
                        width,
                        compact,
                      ),
                ],
              ],
            ),
          ),
        ),
        if (budgeted) ...[
          const SizedBox(height: 10),
          Text(
            'Κόκκινο: υπέρβαση σε μετρητά, αφαιρείται από το «Προς ανάθεση» '
            'του επόμενου μήνα. Κίτρινο: υπέρβαση με κάρτα, μένει χρέος στην '
            'κάρτα.',
            style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
          ),
        ],
      ],
    );
  }

  static const _headerStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w800,
    color: Color(0xFF52606D),
  );

  /// The columns of every row; a phone has no room for the assigned one.
  Widget _line({
    required double width,
    required bool compact,
    required Widget name,
    required Widget assigned,
    required Widget activity,
    required Widget available,
  }) => Row(
    children: [
      Expanded(child: name),
      for (final cell in [if (!compact) assigned, activity, available])
        SizedBox(
          width: width,
          child: Align(alignment: Alignment.centerRight, child: cell),
        ),
    ],
  );

  Widget _groupRow(
    String group,
    List<String> labels,
    double width,
    bool compact,
  ) {
    var assigned = 0;
    var activity = 0;
    var available = 0;
    for (final label in labels) {
      final of = snapshot.categories[label];
      if (of == null) continue;
      assigned += of.assigned;
      activity += of.activity;
      available += of.available;
    }
    const style = TextStyle(fontWeight: FontWeight.w700);
    return InkWell(
      onTap: () => onToggleGroup(group),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        color: const Color(0xFFF0F4F8),
        child: _line(
          width: width,
          compact: compact,
          name: Row(
            children: [
              Icon(
                collapsed.contains(group)
                    ? Icons.chevron_right
                    : Icons.expand_more,
                size: 18,
              ),
              Flexible(
                child: Text(
                  _budgetGroupTitle(group),
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
          ),
          assigned: Text(
            snapshot.budgeted ? _money(assigned) : '—',
            style: style,
          ),
          activity: Text(_money(activity), style: style),
          available: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              snapshot.budgeted ? _money(available) : '—',
              style: style,
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryRow(
    String label,
    CategoryMonth of,
    double width,
    bool compact,
  ) {
    final name = label.substring(label.indexOf(':') + 1).trim();
    final background = of.available > 0
        ? const Color(0xFFD5F0DC)
        : of.available == 0
        ? const Color(0xFFEDF1F5)
        : of.cashOverspent > 0
        ? const Color(0xFFF9D9D4)
        : const Color(0xFFFCEBC3);
    return Padding(
      key: ValueKey('budget:$label'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: _line(
        width: width,
        compact: compact,
        name: Padding(
          padding: const EdgeInsets.only(left: 24),
          child: Text(name, overflow: TextOverflow.ellipsis),
        ),
        assigned: Text(snapshot.budgeted ? _money(of.assigned) : '—'),
        activity: Text(_money(of.activity)),
        available: snapshot.budgeted
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(_money(of.available)),
              )
            : const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text('—'),
              ),
      ),
    );
  }
}
