part of '../main.dart';

/// The scheduled / recurring transactions: what is due, what comes next.
class _ScheduledPage extends StatelessWidget {
  const _ScheduledPage({
    required this.items,
    required this.currency,
    required this.dateFormat,
    required this.onNew,
    required this.onEnter,
    required this.onSkip,
    required this.onEdit,
    required this.onDelete,
  });

  final List<ScheduledTransaction> items;
  final NumberFormat currency;
  final DateFormat dateFormat;
  final VoidCallback onNew;
  final ValueChanged<ScheduledTransaction> onEnter;
  final ValueChanged<ScheduledTransaction> onSkip;
  final ValueChanged<ScheduledTransaction> onEdit;
  final ValueChanged<ScheduledTransaction> onDelete;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    // A split is one entry, shown by its first part.
    final sorted = [
      for (final parts in ScheduledTransaction.groups(items).values)
        parts.first,
    ]..sort((a, b) => a.nextDate.compareTo(b.nextDate));
    final due = [
      for (final item in sorted)
        if (!item.nextDate.isAfter(today)) item,
    ];
    final upcoming = [
      for (final item in sorted)
        if (item.nextDate.isAfter(today)) item,
    ];
    final groups = ScheduledTransaction.groups(items);
    Widget section(String title, List<ScheduledTransaction> list) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ),
        for (final item in list)
          _ScheduledTile(
            item: item,
            parts: groups[item.groupId]!,
            currency: currency,
            dateFormat: dateFormat,
            overdue: item.nextDate.isBefore(today),
            onEnter: () => onEnter(item),
            onSkip: () => onSkip(item),
            onEdit: () => onEdit(item),
            onDelete: () => onDelete(item),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Προγραμματισμένες συναλλαγές',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            FilledButton.icon(
              onPressed: onNew,
              icon: const Icon(Icons.add),
              label: const Text('Νέα'),
            ),
          ],
        ),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Δεν υπάρχουν προγραμματισμένες συναλλαγές. Πατήστε «Νέα» '
                  'για να προσθέσετε μία, π.χ. ένα πάγιο έξοδο που επαναλαμβάνεται.',
                ),
              ),
            ),
          ),
        if (due.isNotEmpty) section('Προς καταχώρηση', due),
        if (upcoming.isNotEmpty) section('Επόμενες', upcoming),
      ],
    );
  }
}

class _ScheduledTile extends StatelessWidget {
  const _ScheduledTile({
    required this.item,
    required this.parts,
    required this.currency,
    required this.dateFormat,
    required this.overdue,
    required this.onEnter,
    required this.onSkip,
    required this.onEdit,
    required this.onDelete,
  });

  final ScheduledTransaction item;
  final List<ScheduledTransaction> parts;
  final NumberFormat currency;
  final DateFormat dateFormat;
  final bool overdue;
  final VoidCallback onEnter;
  final VoidCallback onSkip;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final split = parts.length > 1;
    final isTransfer = _transferPayee.hasMatch(item.payee.trim());
    final details = [
      dateFormat.format(item.nextDate),
      item.account,
      item.frequency.label,
      if (split)
        'Split (${parts.length} μέρη)'
      else if (!isTransfer && item.category.isNotEmpty)
        item.category,
      if (item.memo.isNotEmpty) item.memo,
    ].join(' · ');
    final net = parts.fold<int>(0, (sum, part) => sum + part.netCents);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: overdue ? const Color(0xFFFFF4E5) : null,
      child: ListTile(
        onTap: onEdit,
        leading: Icon(
          overdue ? Icons.event_busy_outlined : Icons.event_outlined,
          color: overdue ? const Color(0xFFB25E09) : const Color(0xFF52667A),
        ),
        title: Text(
          item.payee.isEmpty ? 'Χωρίς δικαιούχο' : item.payee,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              currency.format(fromCents(net)),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: net < 0
                    ? const Color(0xFFB42318)
                    : const Color(0xFF067647),
              ),
            ),
            IconButton(
              tooltip: 'Καταχώρηση συναλλαγής',
              onPressed: onEnter,
              icon: const Icon(Icons.check_circle_outline),
            ),
            PopupMenuButton<String>(
              tooltip: 'Περισσότερα',
              onSelected: (value) {
                switch (value) {
                  case 'skip':
                    onSkip();
                  case 'edit':
                    onEdit();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'skip',
                  child: Text(
                    item.frequency == Frequency.once
                        ? 'Παράλειψη (διαγραφή)'
                        : 'Παράλειψη αυτής της φοράς',
                  ),
                ),
                const PopupMenuItem(value: 'edit', child: Text('Επεξεργασία')),
                const PopupMenuItem(value: 'delete', child: Text('Διαγραφή')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Form to add or change a scheduled transaction.
class _ScheduledEditorDialog extends StatefulWidget {
  const _ScheduledEditorDialog({
    required this.initial,
    required this.accounts,
    required this.payees,
    required this.categories,
  });

  final ScheduledTransaction? initial;
  final List<String> accounts;
  final List<String> payees;

  /// `Group: Name` labels.
  final List<String> categories;

  @override
  State<_ScheduledEditorDialog> createState() => _ScheduledEditorDialogState();
}

class _ScheduledEditorDialogState extends State<_ScheduledEditorDialog> {
  late final TextEditingController _amount;
  late final TextEditingController _memo;
  late final TextEditingController _payee;
  late final TextEditingController _category;
  late bool _outflow = (widget.initial?.inflowCents ?? 0) == 0;
  late String? _account = widget.initial?.account;
  late Frequency _frequency = widget.initial?.frequency ?? Frequency.monthly;
  late DateTime _date =
      widget.initial?.nextDate ?? DateUtils.dateOnly(DateTime.now());
  final _payeeFocus = FocusNode();
  String? _error;

  bool get _isTransfer => _transferPayee.hasMatch(_payee.text.trim());

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final cents = initial == null
        ? 0
        : initial.outflowCents + initial.inflowCents;
    _amount = TextEditingController(
      text: cents == 0 ? '' : _formatAmountInput(fromCents(cents)),
    );
    _memo = TextEditingController(text: initial?.memo ?? '');
    _payee = TextEditingController(text: initial?.payee ?? '');
    _category = TextEditingController(
      text: initial == null || initial.category.isEmpty
          ? ''
          : initial.categoryGroup.isEmpty
          ? initial.category
          : '${initial.categoryGroup}: ${initial.category}',
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    _payee.dispose();
    _category.dispose();
    _payeeFocus.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date = picked);
  }

  void _save() {
    final text = _amount.text.trim();
    final parsed = text.isEmpty ? null : _parseAmountInput(text);
    if (parsed == null || parsed <= 0) {
      setState(() => _error = 'Συμπληρώστε ένα έγκυρο ποσό.');
      return;
    }
    final account = _account;
    if (account == null) {
      setState(() => _error = 'Επιλέξτε λογαριασμό.');
      return;
    }
    final payee = _payee.text.trim();
    final transfer = _transferPayee.firstMatch(payee);
    if (transfer != null) {
      final target = transfer.group(1)!.trim();
      if (target == account || !widget.accounts.contains(target)) {
        setState(
          () => _error = 'Επιλέξτε άλλον υπαρκτό λογαριασμό για τη μεταφορά.',
        );
        return;
      }
    }
    var group = '';
    var category = '';
    final label = _category.text.trim();
    if (transfer != null) {
      category = _noCategory;
      // One that already had a category (a part of a split) keeps it.
      final before = widget.initial;
      if (before != null && before.payee == payee && before.category != '') {
        category = before.category;
        group = before.categoryGroup;
      }
    } else if (label.isNotEmpty) {
      if (!widget.categories.contains(label)) {
        setState(() => _error = 'Επιλέξτε κατηγορία από τη λίστα.');
        return;
      }
      final separator = label.indexOf(':');
      group = separator < 0 ? '' : label.substring(0, separator).trim();
      category = separator < 0 ? label : label.substring(separator + 1).trim();
    }
    final cents = toCents(parsed);
    final initial = widget.initial;
    final date = DateUtils.dateOnly(_date);
    Navigator.pop(
      context,
      initial == null
          ? ScheduledTransaction(
              account: account,
              payee: payee,
              category: category,
              categoryGroup: group,
              memo: _memo.text.trim(),
              outflowCents: _outflow ? cents : 0,
              inflowCents: _outflow ? 0 : cents,
              flag: '',
              frequency: _frequency,
              nextDate: date,
            )
          : initial.copyWith(
              account: account,
              payee: payee,
              category: category,
              categoryGroup: group,
              memo: _memo.text.trim(),
              outflowCents: _outflow ? cents : 0,
              inflowCents: _outflow ? 0 : cents,
              frequency: _frequency,
              nextDate: date,
              // A changed date sets the day the monthly series aims for.
              anchorDay: date.day,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final transferTargets = [
      for (final account in widget.accounts)
        if (account != _account) 'Transfer : $account',
    ];
    return AlertDialog(
      title: Text(
        widget.initial == null ? 'Νέα προγραμματισμένη' : 'Προγραμματισμένη',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    label: Text('Έξοδο'),
                    icon: Icon(Icons.arrow_upward),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text('Έσοδο'),
                    icon: Icon(Icons.arrow_downward),
                  ),
                ],
                selected: {_outflow},
                onSelectionChanged: (value) =>
                    setState(() => _outflow = value.single),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                autofocus: widget.initial == null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Ποσό',
                  suffixText: '€',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: widget.accounts.contains(_account)
                    ? _account
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Λογαριασμός'),
                items: [
                  for (final account in widget.accounts)
                    DropdownMenuItem(value: account, child: Text(account)),
                ],
                onChanged: (value) => setState(() => _account = value),
              ),
              const SizedBox(height: 12),
              RawAutocomplete<String>(
                textEditingController: _payee,
                focusNode: _payeeFocus,
                optionsBuilder: (value) {
                  final query = value.text.trim().toLowerCase();
                  final options = {...transferTargets, ...widget.payees};
                  return options
                      .where(
                        (option) =>
                            query.isEmpty ||
                            option.toLowerCase().contains(query),
                      )
                      .take(50);
                },
                onSelected: (_) => setState(() {}),
                fieldViewBuilder:
                    (context, controller, focusNode, onFieldSubmitted) =>
                        TextField(
                          controller: controller,
                          focusNode: focusNode,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Δικαιούχος',
                          ),
                        ),
                optionsViewBuilder: (context, onSelected, options) => Align(
                  alignment: Alignment.topLeft,
                  child: Material(
                    elevation: 4,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxHeight: 220,
                        maxWidth: 420,
                      ),
                      child: ListView(
                        padding: EdgeInsets.zero,
                        shrinkWrap: true,
                        children: [
                          for (final option in options)
                            ListTile(
                              dense: true,
                              title: Text(option),
                              onTap: () => onSelected(option),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_isTransfer)
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'Κατηγορία'),
                  child: Text(
                    'Μεταφορά μεταξύ λογαριασμών',
                    style: TextStyle(color: Colors.blueGrey.shade600),
                  ),
                )
              else
                Autocomplete<String>(
                  initialValue: _category.value,
                  optionsBuilder: (value) {
                    final query = value.text.trim().toLowerCase();
                    return widget.categories
                        .where(
                          (option) =>
                              query.isEmpty ||
                              option.toLowerCase().contains(query),
                        )
                        .take(50);
                  },
                  onSelected: (value) => _category.text = value,
                  fieldViewBuilder:
                      (context, controller, focusNode, onFieldSubmitted) =>
                          TextField(
                            controller: controller,
                            focusNode: focusNode,
                            onChanged: (value) => _category.text = value,
                            decoration: const InputDecoration(
                              labelText: 'Κατηγορία',
                            ),
                          ),
                ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Frequency>(
                initialValue: _frequency,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Επανάληψη'),
                items: [
                  for (final frequency in Frequency.values)
                    DropdownMenuItem(
                      value: frequency,
                      child: Text(frequency.label),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _frequency = value);
                },
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: _frequency == Frequency.once
                        ? 'Ημερομηνία'
                        : 'Επόμενη ημερομηνία',
                    suffixIcon: const Icon(Icons.calendar_today_outlined),
                  ),
                  child: Text(DateFormat('dd/MM/yyyy').format(_date)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _memo,
                decoration: const InputDecoration(labelText: 'Σημείωση'),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Άκυρο'),
        ),
        FilledButton(onPressed: _save, child: const Text('Αποθήκευση')),
      ],
    );
  }
}

/// Date and repeat choice for Make Repeating, as in YNAB's date popup.
class _MakeRepeatingDialog extends StatefulWidget {
  const _MakeRepeatingDialog({required this.transactionDate});
  final DateTime transactionDate;

  @override
  State<_MakeRepeatingDialog> createState() => _MakeRepeatingDialogState();
}

class _MakeRepeatingDialogState extends State<_MakeRepeatingDialog> {
  Frequency _frequency = Frequency.monthly;
  late DateTime _date = _firstDate(Frequency.monthly);
  bool _dateChosen = false;

  /// Until the user picks a date, the schedule starts at the occurrence after
  /// the transaction's own date.
  DateTime _firstDate(Frequency frequency) {
    final date = DateUtils.dateOnly(widget.transactionDate);
    return nextOccurrence(date, frequency, date.day) ?? date;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Make Repeating'),
    scrollable: true,
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 330,
            child: CalendarDatePicker(
              key: ValueKey(_date),
              initialDate: _date,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
              onDateChanged: (value) {
                _date = DateUtils.dateOnly(value);
                _dateChosen = true;
              },
            ),
          ),
          const SizedBox(height: 8),
          const Text('Repeat:'),
          const SizedBox(height: 4),
          DropdownButtonFormField<Frequency>(
            initialValue: _frequency,
            isDense: true,
            isExpanded: true,
            items: [
              for (final frequency in Frequency.values)
                DropdownMenuItem(
                  value: frequency,
                  child: Text(
                    frequency == Frequency.once
                        ? 'Ποτέ (μία φορά)'
                        : frequency.label,
                  ),
                ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _frequency = value;
                if (!_dateChosen) _date = _firstDate(value);
              });
            },
          ),
          const SizedBox(height: 10),
          Text(
            'Η συναλλαγή γίνεται προγραμματισμένη και φεύγει από τη λίστα '
            'μέχρι την καταχώρησή της.',
            style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Άκυρο'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, (date: _date, frequency: _frequency)),
        child: const Text('Αποθήκευση'),
      ),
    ],
  );
}
