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
class _BudgetPage extends StatefulWidget {
  const _BudgetPage({
    required this.month,
    required this.today,
    required this.snapshot,
    required this.categories,
    required this.collapsed,
    required this.currency,
    required this.onMonth,
    required this.onToggleGroup,
    required this.onAssign,
    required this.tableMissing,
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

  /// Sets what categories are given in [month].
  final ValueChanged<Map<String, int>> onAssign;

  /// The budget cannot be synced yet.
  final bool tableMissing;

  @override
  State<_BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<_BudgetPage> {
  /// The category whose amount is being typed.
  String? _editing;

  DateTime get month => widget.month;
  DateTime get today => widget.today;
  BudgetSnapshot get snapshot => widget.snapshot;
  List<String> get categories => widget.categories;
  Set<String> get collapsed => widget.collapsed;
  NumberFormat get currency => widget.currency;
  ValueChanged<DateTime> get onMonth => widget.onMonth;
  ValueChanged<String> get onToggleGroup => widget.onToggleGroup;

  /// The rows by group. A category that no list offers (hidden) appears only
  /// while it has money or movement.
  Map<String, List<String>> _groups() {
    final labels = {
      for (final label in categories)
        if (_groupOfLabel(label) != inflowGroup && label != noCategoryName)
          label,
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

  String _nameOf(String label) =>
      label.substring(label.indexOf(':') + 1).trim();

  int _assignedTo(String label) => snapshot.categories[label]?.assigned ?? 0;

  /// The category shown under [label], or null at the end.
  String? _after(String label) {
    final shown = [
      for (final group in _groups().entries)
        if (!collapsed.contains(group.key)) ...group.value,
    ];
    final index = shown.indexOf(label) + 1;
    return index > 0 && index < shown.length ? shown[index] : null;
  }

  void _finishEditing(String label, String? text, {bool next = false}) {
    final current = _assignedTo(label);
    final amount = text == null ? null : parseAssignment(text, current);
    final following = next ? _after(label) : null;
    if (_editing == label) setState(() => _editing = following);
    if (amount != null && amount != current) {
      widget.onAssign({label: amount});
    }
  }

  /// Moves money between two categories, or to and from Ready to Assign.
  Future<void> _move(String label) async {
    final available = snapshot.categories[label]?.available ?? 0;
    final move = await showDialog<({String from, String to, int cents})>(
      context: context,
      builder: (context) => _MoveMoneyDialog(
        // Ready to Assign is the empty label.
        options: {
          '': 'Προς ανάθεση (${_money(snapshot.readyToAssign)})',
          for (final labels in _groups().values)
            for (final item in labels)
              item:
                  '${_nameOf(item)} '
                  '(${_money(snapshot.categories[item]?.available ?? 0)})',
        },
        from: available > 0 ? label : '',
        to: available > 0 ? '' : label,
        cents: available.abs(),
      ),
    );
    if (move == null || !mounted) return;
    widget.onAssign({
      if (move.from.isNotEmpty) move.from: _assignedTo(move.from) - move.cents,
      if (move.to.isNotEmpty) move.to: _assignedTo(move.to) + move.cents,
    });
  }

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
        if (widget.tableMissing)
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text(
              'Ο προϋπολογισμός δεν συγχρονίζεται ακόμα: τρέξτε το '
              'supabase/schema.sql στο Supabase.',
              style: TextStyle(color: Color(0xFFB45309)),
            ),
          ),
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

  /// The assigned amount of a row: a click turns it into a field. Enter goes
  /// on to the category below, Escape leaves the amount as it was.
  Widget _assignedCell(String label, CategoryMonth of) {
    if (!snapshot.budgeted) return const Text('—');
    if (_editing == label) {
      return _AssignField(
        key: ValueKey('assign:$label'),
        cents: of.assigned,
        onDone: (text, next) => _finishEditing(label, text, next: next),
      );
    }
    return InkWell(
      onTap: () => setState(() => _editing = label),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(_money(of.assigned)),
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
        assigned: _assignedCell(label, of),
        activity: Text(_money(of.activity)),
        available: snapshot.budgeted
            ? Tooltip(
                message: 'Μετακίνηση χρημάτων',
                waitDuration: const Duration(milliseconds: 600),
                child: InkWell(
                  onTap: () => _move(label),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(_money(of.available)),
                  ),
                ),
              )
            : const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text('—'),
              ),
      ),
    );
  }
}

/// The field an assigned amount is typed in. [onDone] gets the text, or null
/// when cancelled, and whether to go on to the next category.
class _AssignField extends StatefulWidget {
  const _AssignField({super.key, required this.cents, required this.onDone});

  final int cents;
  final void Function(String? text, bool next) onDone;

  @override
  State<_AssignField> createState() => _AssignFieldState();
}

class _AssignFieldState extends State<_AssignField> {
  late final _controller = TextEditingController(
    text: widget.cents == 0
        ? ''
        : fromCents(widget.cents).toStringAsFixed(2).replaceAll('.', ','),
  );
  late final _focus = FocusNode()..addListener(_onFocus);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  void _onFocus() {
    if (!_focus.hasFocus) _finish(_controller.text);
  }

  void _finish(String? text, {bool next = false}) {
    if (_done) return;
    _done = true;
    widget.onDone(text, next);
  }

  @override
  void dispose() {
    _done = true;
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () => _finish(null),
    },
    child: TextField(
      controller: _controller,
      focusNode: _focus,
      autofocus: true,
      textAlign: TextAlign.right,
      style: const TextStyle(fontSize: 14),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        border: OutlineInputBorder(),
      ),
      onEditingComplete: () => _finish(_controller.text, next: true),
      onTapOutside: (_) => _focus.unfocus(),
    ),
  );
}

class _MoveMoneyDialog extends StatefulWidget {
  const _MoveMoneyDialog({
    required this.options,
    required this.from,
    required this.to,
    required this.cents,
  });

  /// Label → text, Ready to Assign being the empty label.
  final Map<String, String> options;
  final String from;
  final String to;
  final int cents;

  @override
  State<_MoveMoneyDialog> createState() => _MoveMoneyDialogState();
}

class _MoveMoneyDialogState extends State<_MoveMoneyDialog> {
  late String _from = widget.from;
  late String _to = widget.to;
  late final _amount = TextEditingController(
    text: widget.cents == 0
        ? ''
        : fromCents(widget.cents).toStringAsFixed(2).replaceAll('.', ','),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int get _cents => parseAssignment(_amount.text, 0) ?? 0;

  bool get _valid => _cents > 0 && _from != _to;

  void _save() {
    if (_valid) Navigator.pop(context, (from: _from, to: _to, cents: _cents));
  }

  Widget _picker(String label, String value, ValueChanged<String> onChanged) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in widget.options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Text(option.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (choice) {
          if (choice != null) setState(() => onChanged(choice));
        },
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Μετακίνηση χρημάτων'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _amount,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Ποσό (€)'),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          _picker('Από', _from, (value) => _from = value),
          const SizedBox(height: 12),
          _picker('Προς', _to, (value) => _to = value),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Άκυρο'),
      ),
      FilledButton(
        onPressed: _valid ? _save : null,
        child: const Text('Μετακίνηση'),
      ),
    ],
  );
}
