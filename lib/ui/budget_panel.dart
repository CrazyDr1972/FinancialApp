part of '../main.dart';

const _budgetPanelWidth = 320.0;

/// The page width from which the panel sits beside the budget.
const _budgetPanelFrom = 1000.0;

String _monthName(DateTime month) =>
    DateFormat('LLLL yyyy', 'el_GR').format(month);

String _autoAssignTitle(AutoAssign kind) => switch (kind) {
  AutoAssign.underfunded => 'Όσα λείπουν',
  AutoAssign.assignedLastMonth => 'Ανατεθέν προηγ. μήνα',
  AutoAssign.spentLastMonth => 'Έξοδα προηγ. μήνα',
  AutoAssign.averageAssigned => 'Μέση ανάθεση',
  AutoAssign.averageSpent => 'Μέσα έξοδα',
  AutoAssign.resetAvailable => 'Επιστροφή διαθέσιμων',
  AutoAssign.resetAssigned => 'Μηδενισμός ανατεθέντων',
};

String _targetTitle(CategoryTarget target, String amount) {
  final verb = target.refill ? 'Συμπλήρωση έως' : 'Επιπλέον';
  final due = target.due;
  return switch (target.cadence) {
    TargetCadence.monthly => '$verb $amount κάθε μήνα',
    TargetCadence.yearly when due != null =>
      '$verb $amount κάθε χρόνο, έως ${DateFormat('LLLL', 'el_GR').format(due)}',
    _ => '$verb $amount${due == null ? '' : ' έως ${_monthName(due)}'}',
  };
}

/// The side panel of the budget page and what it does.
extension _BudgetPanel on _BudgetPageState {
  TargetProgress? _progress(String label) {
    final target = widget.targets[label];
    if (target == null) return null;
    return targetProgress(
      target,
      label,
      month: month,
      snapshot: snapshot,
      assigned: widget.assigned,
    );
  }

  AutoAssignPlan _plan(AutoAssign kind, List<String> labels) => autoAssign(
    kind,
    labels,
    month: month,
    snapshot: snapshot,
    recompute: widget.recompute,
    targets: widget.targets,
    assigned: widget.assigned,
  );

  /// Under a category's name: how far its target is this month.
  Widget _targetLine(String label) {
    final progress = _progress(label);
    if (progress == null) return const SizedBox.shrink();
    final missing = progress.missing;
    final color = missing > 0
        ? const Color(0xFFB45309)
        : const Color(0xFF1B7F3B);
    return Padding(
      padding: const EdgeInsets.only(top: 2, right: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: LinearProgressIndicator(
              value: progress.share == 0
                  ? 1
                  : ((progress.share - missing) / progress.share).clamp(0, 1),
              minHeight: 3,
              color: color,
              backgroundColor: const Color(0xFFE1E8EF),
            ),
          ),
          Text(
            missing > 0
                ? 'Στόχος: λείπουν ${_money(missing)}'
                : 'Στόχος: καλύφθηκε',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: color),
          ),
        ],
      ),
    );
  }

  void _select(String label) {
    if (!_side) {
      _showPanel(label);
      return;
    }
    _update(() => _selected = _selected == label ? null : label);
  }

  /// The panel as a dialog, where there is no room beside the list. Every
  /// choice closes it first, as its figures would be out of date after.
  Future<void> _showPanel(String? label) => showDialog<void>(
    context: context,
    builder: (dialog) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: _panel(label, close: () => Navigator.pop(dialog)),
        ),
      ),
    ),
  );

  /// The month's summary and Auto-Assign, or the same for one category.
  Widget _panel(String? label, {VoidCallback? close}) {
    final labels = label == null ? _allLabels() : [label];
    return Column(
      key: const ValueKey('budget-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label == null) ...[
          _summaryCard(),
        ] else ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  _nameOf(label),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Κλείσιμο',
                onPressed: close ?? () => _update(() => _selected = null),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          _balanceCard(label),
          const SizedBox(height: 10),
          _targetCard(label, close),
        ],
        const SizedBox(height: 10),
        _autoAssignCard(labels, confirm: label == null, close: close),
      ],
    );
  }

  Widget _card(String title, List<Widget> children) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );

  Widget _amountLine(String text, int cents, {bool strong = false}) {
    final style = TextStyle(
      fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(text, style: style)),
          Text(_money(cents), style: style),
        ],
      ),
    );
  }

  Widget _summaryCard() {
    var assigned = 0;
    var activity = 0;
    var available = 0;
    for (final of in snapshot.categories.values) {
      assigned += of.assigned;
      activity += of.activity;
      available += of.available;
    }
    return _card('Σύνοψη · ${_monthName(month)}', [
      _amountLine('Υπόλοιπο από πριν', available - assigned - activity),
      _amountLine('Ανατεθέν', assigned),
      _amountLine('Κίνηση', activity),
      const Divider(),
      _amountLine('Διαθέσιμο', available, strong: true),
    ]);
  }

  Widget _balanceCard(String label) {
    final of = snapshot.categories[label] ?? const CategoryMonth();
    final card = _groupOfLabel(label) == cardPaymentGroup;
    return _card('Διαθέσιμο', [
      _amountLine(
        'Υπόλοιπο από πριν',
        of.available - of.assigned - of.activity,
      ),
      _amountLine('Ανατεθέν', of.assigned),
      if (card)
        _amountLine('Κίνηση', of.activity)
      else ...[
        _amountLine('Κίνηση με μετρητά', of.activity - of.cardActivity),
        _amountLine('Κίνηση με κάρτα', of.cardActivity),
      ],
      const Divider(),
      _amountLine('Διαθέσιμο', of.available, strong: true),
    ]);
  }

  Widget _targetCard(String label, VoidCallback? close) {
    final target = widget.targets[label];
    final progress = _progress(label);
    Future<void> edit() async {
      close?.call();
      final result = await showDialog<({CategoryTarget? target})>(
        context: context,
        builder: (context) =>
            _TargetDialog(name: _nameOf(label), target: target, month: month),
      );
      if (result != null && mounted) widget.onTarget(label, result.target);
    }

    if (target == null) {
      return _card('Στόχος', [
        OutlinedButton.icon(
          onPressed: edit,
          icon: const Icon(Icons.flag_outlined, size: 18),
          label: const Text('Νέος στόχος'),
        ),
      ]);
    }
    return _card('Στόχος', [
      Text(_targetTitle(target, _money(target.amountCents))),
      const SizedBox(height: 8),
      if (progress == null)
        Text(
          'Ο στόχος έχει λήξει.',
          style: TextStyle(color: Colors.blueGrey.shade600),
        )
      else ...[
        if (target.cadence != TargetCadence.monthly) ...[
          _amountLine('Έχουν μπει', progress.funded),
          _amountLine(
            'Μένουν',
            math.max(0, target.amountCents - progress.funded),
          ),
        ],
        _amountLine('Για αυτόν τον μήνα', progress.share),
        if (progress.missing > 0) ...[
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              close?.call();
              widget.onAssign({label: _assignedTo(label) + progress.missing});
            },
            child: Text('Ανάθεση ${_money(progress.missing)}'),
          ),
        ],
      ],
      const SizedBox(height: 4),
      TextButton(onPressed: edit, child: const Text('Αλλαγή στόχου')),
    ]);
  }

  /// [confirm] for changes to many categories at once.
  Widget _autoAssignCard(
    List<String> labels, {
    required bool confirm,
    VoidCallback? close,
  }) {
    return _card('Auto-Assign', [
      for (final kind in AutoAssign.values)
        () {
          final plan = _plan(kind, labels);
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: FilledButton.tonal(
              key: ValueKey('auto:${kind.name}'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: plan.amounts.isEmpty
                  ? null
                  : () {
                      close?.call();
                      _apply(kind, plan, confirm: confirm);
                    },
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _autoAssignTitle(kind),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(_money(plan.figure)),
                ],
              ),
            ),
          );
        }(),
    ]);
  }

  Future<void> _apply(
    AutoAssign kind,
    AutoAssignPlan plan, {
    required bool confirm,
  }) async {
    if (confirm) {
      final change = plan.amounts.entries.fold<int>(
        0,
        (sum, e) => sum + e.value - _assignedTo(e.key),
      );
      final ready = snapshot.readyToAssign - change;
      final labels = plan.amounts.keys.toList()..sort();
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_autoAssignTitle(kind)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final label in labels)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _nameOf(label),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '${_money(_assignedTo(label))} → '
                                  '${_money(plan.amounts[label]!)}',
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const Divider(),
                Text(
                  'Προς ανάθεση: ${_money(snapshot.readyToAssign)} → '
                  '${_money(ready)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ready < 0 ? const Color(0xFFC0392B) : null,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Άκυρο'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Εφαρμογή'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    widget.onAssign(plan.amounts);
  }
}

/// Sets, changes or removes a category's target. Pops null when cancelled.
class _TargetDialog extends StatefulWidget {
  const _TargetDialog({
    required this.name,
    required this.target,
    required this.month,
  });

  final String name;
  final CategoryTarget? target;

  /// The month on the page: the first one a date can be.
  final DateTime month;

  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  late TargetCadence _cadence = widget.target?.cadence ?? TargetCadence.monthly;
  late bool _refill = widget.target?.refill ?? true;
  late DateTime _due = () {
    final due = widget.target?.dueFor(widget.month);
    return widget.target?.due == null || due == null
        ? DateTime(widget.month.year, widget.month.month + 11)
        : due;
  }();
  late final _amount = TextEditingController(
    text: widget.target == null
        ? ''
        : fromCents(
            widget.target!.amountCents,
          ).toStringAsFixed(2).replaceAll('.', ','),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int get _cents => parseAssignment(_amount.text, 0) ?? 0;

  /// The next three years, and a later date already chosen.
  List<DateTime> get _months {
    final months = [
      for (var i = 0; i < 36; i++)
        DateTime(widget.month.year, widget.month.month + i),
    ];
    return months.contains(_due) ? months : [...months, _due];
  }

  void _save() {
    if (_cents <= 0) return;
    Navigator.pop(context, (
      target: CategoryTarget(
        amountCents: _cents,
        cadence: _cadence,
        refill: _refill,
        due: _cadence == TargetCadence.monthly ? null : _due,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Στόχος · ${widget.name}'),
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
          DropdownButtonFormField<TargetCadence>(
            initialValue: _cadence,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Πότε'),
            items: const [
              DropdownMenuItem(
                value: TargetCadence.monthly,
                child: Text('Κάθε μήνα'),
              ),
              DropdownMenuItem(
                value: TargetCadence.yearly,
                child: Text('Κάθε χρόνο, έως έναν μήνα'),
              ),
              DropdownMenuItem(
                value: TargetCadence.once,
                child: Text('Μία φορά, έως έναν μήνα'),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _cadence = value);
            },
          ),
          if (_cadence != TargetCadence.monthly) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<DateTime>(
              initialValue: _due,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Έως τον'),
              items: [
                for (final month in _months)
                  DropdownMenuItem(
                    value: month,
                    child: Text(_monthName(month)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _due = value);
              },
            ),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<bool>(
            initialValue: _refill,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Τρόπος'),
            items: const [
              DropdownMenuItem(
                value: true,
                child: Text('Συμπλήρωση έως το ποσό'),
              ),
              DropdownMenuItem(
                value: false,
                child: Text('Επιπλέον, ό,τι κι αν έχει μείνει'),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _refill = value);
            },
          ),
        ],
      ),
    ),
    actions: [
      if (widget.target != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (target: null)),
          child: const Text('Διαγραφή'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Άκυρο'),
      ),
      FilledButton(
        onPressed: _cents > 0 ? _save : null,
        child: const Text('Αποθήκευση'),
      ),
    ],
  );
}
