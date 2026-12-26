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
    required this.shown,
    required this.onShow,
    required this.onNewCategory,
    required this.onShowTransactions,
    required this.transactions,
    required this.padding,
    required this.assigned,
    required this.targets,
    required this.onTarget,
    required this.recompute,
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

  /// Categories with nothing in them yet that were added to [month]'s page.
  final Set<String> shown;
  final ValueChanged<String> onShow;

  /// Stores a category that did not exist.
  final ValueChanged<String> onNewCategory;

  /// Opens the window with all the transactions of a category.
  final ValueChanged<String> onShowTransactions;

  /// The transactions behind each category's activity.
  final Map<String, List<Transaction>> transactions;

  final EdgeInsets padding;

  /// The amounts given in every month, per month and label.
  final Map<DateTime, Map<String, int>> assigned;

  /// The targets by category label.
  final Map<String, CategoryTarget> targets;
  final void Function(String label, CategoryTarget? target) onTarget;

  /// The budget with [month]'s amounts changed to these.
  final BudgetSnapshot Function(Map<String, int> amounts) recompute;

  @override
  State<_BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<_BudgetPage> {
  /// The category whose amount is being typed.
  String? _editing;

  /// The category the side panel is about, or null for the whole month.
  String? _selected;

  /// Whether the panel sits beside the list (else it opens as a dialog).
  bool _side = false;

  /// [setState] for the panel's extension, which may not call it itself.
  void _update(VoidCallback change) => setState(change);

  DateTime get month => widget.month;
  DateTime get today => widget.today;
  BudgetSnapshot get snapshot => widget.snapshot;
  List<String> get categories => widget.categories;
  Set<String> get collapsed => widget.collapsed;
  NumberFormat get currency => widget.currency;
  ValueChanged<DateTime> get onMonth => widget.onMonth;
  ValueChanged<String> get onToggleGroup => widget.onToggleGroup;

  bool _hasMoney(CategoryMonth? of) =>
      of != null && (of.activity != 0 || of.assigned != 0 || of.available != 0);

  /// Every category there is to budget, by name: the offered ones, the cards'
  /// payment ones and any other with money or movement (hidden ones).
  List<String> _allLabels() => {
    for (final label in categories)
      if (_groupOfLabel(label) != inflowGroup && label != noCategoryName) label,
    for (final card in snapshot.cards) cardPaymentLabel(card),
    ...widget.targets.keys,
    for (final entry in snapshot.categories.entries)
      if (_hasMoney(entry.value)) entry.key,
  }.toList()..sort();

  bool _isShown(String label) =>
      widget.shown.contains(label) ||
      (snapshot.budgeted && widget.targets.containsKey(label)) ||
      _hasMoney(snapshot.categories[label]);

  /// The rows by group: the categories with money or movement and those added
  /// by hand. In a budgeted month a group stays even with no rows, for its
  /// add button.
  Map<String, List<String>> _groups() {
    final groups = <String, List<String>>{};
    for (final label in _allLabels()) {
      final shown = _isShown(label);
      if (!shown && !snapshot.budgeted) continue;
      final rows = groups.putIfAbsent(_groupOfLabel(label), () => []);
      if (shown) rows.add(label);
    }
    groups.removeWhere((name, rows) => rows.isEmpty && !_canAddTo(name));
    final names = groups.keys.toList()..sort(_compareGroups);
    return {for (final name in names) name: groups[name]!};
  }

  static int _compareGroups(String a, String b) {
    final rank = _budgetGroupRank(a) - _budgetGroupRank(b);
    return rank != 0 ? rank : a.compareTo(b);
  }

  static bool _canAddTo(String group) =>
      group.isNotEmpty && group != _hiddenCategoryGroup;

  /// Brings a category of [group] to the page, a new one if asked, and starts
  /// typing what it is given.
  Future<void> _add(String group) async {
    final all = _allLabels();
    final inGroup = [
      for (final label in all)
        if (_groupOfLabel(label) == group) label,
    ];
    final choice = await showDialog<({String name, bool isNew})>(
      context: context,
      builder: (context) => _AddCategoryDialog(
        group: _budgetGroupTitle(group),
        available: [
          for (final label in inGroup)
            if (!_isShown(label)) _nameOf(label),
        ],
        shown: [
          for (final label in inGroup)
            if (_isShown(label)) _nameOf(label),
        ],
        elsewhere: {
          for (final label in all)
            if (_groupOfLabel(label) != group)
              _foldName(_nameOf(label)): _budgetGroupTitle(
                _groupOfLabel(label),
              ),
        },
        // The payment categories follow the card accounts.
        canCreate: group != cardPaymentGroup,
      ),
    );
    if (choice == null || !mounted) return;
    final label = '$group: ${choice.name}';
    if (choice.isNew) widget.onNewCategory(label);
    if (collapsed.contains(group)) onToggleGroup(group);
    widget.onShow(label);
    // A phone has no assigned column to type in.
    if (MediaQuery.sizeOf(context).width >= _compactWidth) {
      setState(() => _editing = label);
    }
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
          // Money can go to a category that has no row yet.
          for (final item
              in _allLabels()..sort(
                (a, b) => _compareGroups(_groupOfLabel(a), _groupOfLabel(b)),
              ))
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
    final selected = _selected;
    Widget page(bool side) => Column(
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
            _monthTotals(),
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
            if (budgeted && !side)
              OutlinedButton.icon(
                onPressed: () => _showPanel(null),
                icon: const Icon(Icons.bolt, size: 18),
                label: const Text('Auto-Assign'),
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = budgeted && constraints.maxWidth >= _budgetPanelFrom;
        _side = side;
        final list = SingleChildScrollView(
          padding: widget.padding,
          child: page(side),
        );
        if (!side) return list;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            SizedBox(
              width: _budgetPanelWidth,
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  top: widget.padding.top,
                  right: 16,
                  bottom: widget.padding.bottom,
                ),
                child: _panel(selected),
              ),
            ),
          ],
        );
      },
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

  /// What the month's categories were given, what was spent from them and the
  /// difference. The cards' payment categories stay out: what they hold is
  /// spending already counted in its own category.
  Widget _monthTotals() {
    var assigned = 0;
    var spent = 0;
    for (final entry in snapshot.categories.entries) {
      if (_groupOfLabel(entry.key) == cardPaymentGroup) continue;
      assigned += entry.value.assigned;
      spent -= entry.value.activity;
    }
    final difference = assigned - spent;
    Widget total(String label, String text, {Color? color}) => Column(
      key: ValueKey('total:$label'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          text,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        Text(
          label,
          style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
        ),
      ],
    );
    return Wrap(
      spacing: 20,
      children: [
        total('Ανατεθέν', snapshot.budgeted ? _money(assigned) : '—'),
        total('Ξοδεύτηκε', _money(spent)),
        total(
          'Διαφορά',
          !snapshot.budgeted
              ? '—'
              : '${difference > 0 ? '+' : ''}${_money(difference)}',
          color: !snapshot.budgeted || difference == 0
              ? null
              : difference > 0
              ? const Color(0xFF1B7F3B)
              : const Color(0xFFC0392B),
        ),
      ],
    );
  }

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
              if (snapshot.budgeted && _canAddTo(group))
                IconButton(
                  key: ValueKey('add:$group'),
                  tooltip: 'Προσθήκη κατηγορίας',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28),
                  iconSize: 18,
                  color: Theme.of(context).colorScheme.primary,
                  onPressed: () => _add(group),
                  icon: const Icon(Icons.add_circle_outline),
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

  /// [child] with the month's transactions of [label] shown on hover.
  Widget _withTransactions(String label, Widget child) {
    final list = widget.transactions[label];
    if (list == null) return child;
    return Tooltip(
      waitDuration: const Duration(milliseconds: 350),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD5DEE7)),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10)],
      ),
      richMessage: WidgetSpan(child: _transactionList(label, list)),
      child: child,
    );
  }

  /// A tooltip cannot be scrolled, so it lists only the newest ones.
  static const _tooltipRows = 20;

  Widget _transactionList(String label, List<Transaction> list) {
    final card = _groupOfLabel(label) == cardPaymentGroup;
    // In a payment category a purchase adds and a payment takes away.
    int cents(Transaction t) => card ? -t.netCents : t.netCents;
    final rest = list.skip(_tooltipRows);
    const style = TextStyle(fontSize: 12, color: Color(0xFF1F2933));
    final faint = style.copyWith(color: const Color(0xFF7B8794));
    Widget cell(String text, {double? width, TextStyle? of}) {
      final content = Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: of ?? style,
      );
      return Padding(
        padding: const EdgeInsets.only(right: 10, bottom: 3),
        child: width == null
            ? content
            : ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width),
                child: content,
              ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (card)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              'Αγορές και πληρωμές της κάρτας. Από μια αγορά περνά εδώ μόνο '
              'όσο καλύπτει ο φάκελός της.',
              style: faint,
            ),
          ),
        Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            for (final t in list.take(_tooltipRows))
              TableRow(
                children: [
                  cell(DateFormat('dd/MM').format(t.date), of: faint),
                  cell(t.payee.isEmpty ? '—' : t.payee, width: 220),
                  cell(t.account, width: 130, of: faint),
                  cell(t.memo, width: 200, of: faint),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(_money(cents(t)), style: style),
                  ),
                ],
              ),
          ],
        ),
        if (rest.isNotEmpty)
          Text(
            'και ${rest.length} παλαιότερες: '
            '${_money(rest.fold(0, (sum, t) => sum + cents(t)))}',
            style: faint,
          ),
      ],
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
    return GestureDetector(
      key: ValueKey('budget:$label'),
      behavior: HitTestBehavior.opaque,
      // Right click, on the desktop only.
      onSecondaryTapDown: compact
          ? null
          : (details) => _rowMenu(label, details.globalPosition),
      child: Container(
        color: _side && _selected == label ? const Color(0xFFE5ECFB) : null,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: _line(
          width: width,
          compact: compact,
          name: Padding(
            padding: const EdgeInsets.only(left: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: snapshot.budgeted ? () => _select(label) : null,
                  child: _withTransactions(
                    label,
                    Text(name, overflow: TextOverflow.ellipsis),
                  ),
                ),
                _targetLine(label),
              ],
            ),
          ),
          assigned: _assignedCell(label, of),
          activity: _withTransactions(label, Text(_money(of.activity))),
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
      ),
    );
  }

  Future<void> _rowMenu(String label, Offset position) async {
    final area = Overlay.of(context).context.findRenderObject() as RenderBox;
    final at = area.globalToLocal(position);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & area.size),
      items: const [
        PopupMenuItem(value: 'transactions', child: Text('Κινήσεις')),
      ],
    );
    if (choice == 'transactions' && mounted) widget.onShowTransactions(label);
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
    // Autofocus alone is not enough right after a dialog closes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_done) _focus.requestFocus();
    });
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

/// [name] as compared with other names: no case, accents or extra spaces.
String _foldName(String name) {
  const accented = 'άέήίόύώϊϋΐΰς';
  const plain = 'αεηιουωιυιυσ';
  final lower = name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return lower.split('').map((letter) {
    final index = accented.indexOf(letter);
    return index < 0 ? letter : plain[index];
  }).join();
}

/// Picks one of a group's categories that have no row yet, or names a new one.
class _AddCategoryDialog extends StatefulWidget {
  const _AddCategoryDialog({
    required this.group,
    required this.available,
    required this.shown,
    required this.elsewhere,
    required this.canCreate,
  });

  final String group;

  /// The names to pick from, and those already on the page.
  final List<String> available;
  final List<String> shown;

  /// Folded name → the other group that has it.
  final Map<String, String> elsewhere;
  final bool canCreate;

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _name => _text.text.trim();

  List<String> get _matches {
    final typed = _foldName(_name);
    return [
      for (final name in widget.available)
        if (_foldName(name).contains(typed)) name,
    ];
  }

  bool _isIn(List<String> names) =>
      names.any((name) => _foldName(name) == _foldName(_name));

  /// A colon separates the group from the name in labels.
  bool get _isNew =>
      widget.canCreate &&
      _name.isNotEmpty &&
      !_name.contains(':') &&
      !_isIn(widget.available) &&
      !_isIn(widget.shown);

  String? get _error {
    if (_name.contains(':')) return 'Χωρίς τον χαρακτήρα «:»';
    if (_isIn(widget.shown)) return 'Υπάρχει ήδη στον προϋπολογισμό';
    return null;
  }

  void _pick(String name, {bool isNew = false}) =>
      Navigator.pop(context, (name: name, isNew: isNew));

  /// Enter takes the matching category, else makes the new one.
  void _submit() {
    if (_name.isEmpty || _error != null) return;
    final matches = _matches;
    final exact = matches.where((n) => _foldName(n) == _foldName(_name));
    if (exact.isNotEmpty) {
      _pick(exact.first);
    } else if (matches.isNotEmpty) {
      _pick(matches.first);
    } else if (_isNew) {
      _pick(_name, isNew: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final other = _isNew ? widget.elsewhere[_foldName(_name)] : null;
    final primary = Theme.of(context).colorScheme.primary;
    return AlertDialog(
      title: Text('Προσθήκη κατηγορίας · ${widget.group}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _text,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.canCreate
                    ? 'Κατηγορία ή νέο όνομα'
                    : 'Κατηγορία',
                errorText: _error,
                helperText: other == null
                    ? null
                    : 'Υπάρχει και στην ομάδα $other',
              ),
              onChanged: (_) => setState(() {}),
              onEditingComplete: _submit,
            ),
            const SizedBox(height: 8),
            if (_isNew)
              ListTile(
                dense: true,
                leading: Icon(Icons.add_circle, color: primary),
                title: Text(
                  '$_newCategoryLabel «$_name»',
                  style: TextStyle(color: primary, fontWeight: FontWeight.w700),
                ),
                onTap: () => _pick(_name, isNew: true),
              ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final name in _matches)
                        ListTile(
                          dense: true,
                          title: Text(name),
                          onTap: () => _pick(name),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.available.isEmpty && _name.isEmpty)
              Text(
                'Όλες οι κατηγορίες της ομάδας φαίνονται ήδη.',
                style: TextStyle(color: Colors.blueGrey.shade600),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Άκυρο'),
        ),
      ],
    );
  }
}
