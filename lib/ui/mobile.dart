part of '../main.dart';

/// Phone layout below this width: lists and full-screen forms instead of the
/// transaction grid.
const double _compactWidth = 600;

/// One line of the phone transaction list: a day header or a transaction
/// (a split shows once, with all its parts).
sealed class _MobileEntry {
  const _MobileEntry();
}

class _MobileDayHeader extends _MobileEntry {
  const _MobileDayHeader(this.date, this.netCents);
  final DateTime date;
  final int netCents;
}

/// The collapsible tab that holds every future-dated transaction.
class _MobileFutureHeader extends _MobileEntry {
  const _MobileFutureHeader(
    this.count,
    this.netCents,
    this.expanded, [
    this.pending = 0,
  ]);
  final int count;

  /// Scheduled ones among them whose date has come.
  final int pending;
  final int netCents;
  final bool expanded;
}

class _MobileTransactionEntry extends _MobileEntry {
  const _MobileTransactionEntry(this.transaction, [this.splitParts]);
  final Transaction transaction;
  final List<Transaction>? splitParts;

  int get netCents =>
      splitParts?.fold<int>(0, (sum, part) => sum + part.netCents) ??
      transaction.netCents;
}

String? _splitKeyOf(Transaction transaction) => splitGroupKey(transaction);

/// Groups [transactions] (any order) into day headers and entries, newest
/// day first. Parts of a split (keys in [splitKeys]) become one entry.
/// [scheduled] rows, pending ones included, go with the future ones.
List<_MobileEntry> _mobileEntries(
  List<Transaction> transactions,
  Set<String> splitKeys, {
  DateTime? today,
  bool futureExpanded = false,
  List<Transaction> scheduled = const [],
}) {
  final limit = DateUtils.dateOnly(today ?? DateTime.now());
  bool isFuture(Transaction t) => DateUtils.dateOnly(t.date).isAfter(limit);
  final future = [...transactions.where(isFuture), ...scheduled];
  final keys = {...splitKeys, for (final row in scheduled) ?_splitKeyOf(row)};
  final past = [...transactions.where((t) => !isFuture(t))];
  final pastEntries = _mobileDayEntries(past, splitKeys);
  if (future.isEmpty) return pastEntries;
  final futureEntries = _mobileDayEntries(future, keys);
  final count = futureEntries.whereType<_MobileTransactionEntry>().length;
  final net = futureEntries.whereType<_MobileTransactionEntry>().fold<int>(
    0,
    (sum, entry) => sum + entry.netCents,
  );
  final pending = _mobileDayEntries([
    for (final row in scheduled)
      if (!isFuture(row)) row,
  ], keys).whereType<_MobileTransactionEntry>().length;
  return [
    _MobileFutureHeader(count, net, futureExpanded, pending),
    if (futureExpanded) ...futureEntries,
    ...pastEntries,
  ];
}

List<_MobileEntry> _mobileDayEntries(
  List<Transaction> transactions,
  Set<String> splitKeys,
) {
  final sorted = [...transactions]..sort((a, b) => b.date.compareTo(a.date));
  final splits = <String, List<Transaction>>{};
  for (final transaction in sorted) {
    final key = _splitKeyOf(transaction);
    if (key != null && splitKeys.contains(key)) {
      splits.putIfAbsent(key, () => []).add(transaction);
    }
  }
  final entries = <_MobileEntry>[];
  final emitted = <String>{};
  DateTime? day;
  var headerIndex = -1;
  var dayNet = 0;
  void closeDay() {
    if (headerIndex >= 0) {
      entries[headerIndex] = _MobileDayHeader(day!, dayNet);
    }
  }

  for (final transaction in sorted) {
    final key = _splitKeyOf(transaction);
    final parts = key == null ? null : splits[key];
    if (parts != null && !emitted.add(key!)) continue;
    final date = DateUtils.dateOnly(transaction.date);
    if (date != day) {
      closeDay();
      day = date;
      dayNet = 0;
      headerIndex = entries.length;
      entries.add(_MobileDayHeader(date, 0));
    }
    final entry = _MobileTransactionEntry(transaction, parts);
    dayNet += entry.netCents;
    entries.add(entry);
  }
  closeDay();
  return entries;
}

class _MobileFutureHeaderRow extends StatelessWidget {
  const _MobileFutureHeaderRow({
    required this.header,
    required this.currency,
    required this.onTap,
  });
  final _MobileFutureHeader header;
  final NumberFormat currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: const Color(0xFFE2E8F0),
        padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
        child: Row(
          children: [
            Icon(
              header.expanded ? Icons.expand_less : Icons.expand_more,
              color: const Color(0xFF486581),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Μελλοντικές συναλλαγές (${header.count})'
                '${header.pending == 0 ? '' : ' · ${header.pending} προς καταχώρηση'}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF486581),
                ),
              ),
            ),
            Text(
              currency.format(fromCents(header.netCents)),
              style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileDayHeaderRow extends StatelessWidget {
  const _MobileDayHeaderRow({required this.header, required this.currency});
  final _MobileDayHeader header;
  final NumberFormat currency;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final date = header.date;
    final label = date == today
        ? 'Σήμερα'
        : date == today.subtract(const Duration(days: 1))
        ? 'Χθες'
        : DateFormat('EEEE d MMMM y', 'el_GR').format(date);
    return Container(
      color: const Color(0xFFF1F5F9),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF486581),
              ),
            ),
          ),
          Text(
            currency.format(fromCents(header.netCents)),
            style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _MobileTransactionTile extends StatelessWidget {
  const _MobileTransactionTile({
    required this.entry,
    required this.currency,
    required this.showAccount,
    required this.hasImage,
    required this.onTap,
    required this.onLongPress,
    required this.onClearedTap,
    this.expanded = false,
    this.onToggleExpand,
    this.repeatLabel,
  });

  /// Set for a scheduled transaction's row: how often it repeats.
  final String? repeatLabel;

  final bool expanded;
  final VoidCallback? onToggleExpand;
  final _MobileTransactionEntry entry;
  final NumberFormat currency;
  final bool showAccount;
  final bool hasImage;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onClearedTap;

  @override
  Widget build(BuildContext context) {
    final transaction = entry.transaction;
    final parts = entry.splitParts;
    final net = entry.netCents;
    final category = parts != null
        ? 'Split · ${parts.length} κατηγορίες'
        : transaction.category.isEmpty
        ? 'Χωρίς κατηγορία'
        : transaction.category;
    final memo = parts == null
        ? transaction.memo
        : withoutSplitPrefix(transaction.memo);
    final subtitle = [
      if (showAccount) transaction.account,
      category,
    ].join(' · ');
    final statuses = [
      for (final part in parts ?? [transaction]) part.cleared.toLowerCase(),
    ];
    final status = statuses.every((value) => value == 'reconciled')
        ? 'reconciled'
        : statuses.every((value) => value != 'uncleared')
        ? 'cleared'
        : 'uncleared';
    final (IconData statusIcon, Color statusColor) = switch (status) {
      'reconciled' => (Icons.lock_outline, const Color(0xFF159A9C)),
      'cleared' => (Icons.check_circle, const Color(0xFF159A9C)),
      _ => (Icons.radio_button_unchecked, Colors.blueGrey.shade300),
    };
    final scheduled = repeatLabel != null;
    final pending =
        scheduled &&
        !DateUtils.dateOnly(
          transaction.date,
        ).isAfter(DateUtils.dateOnly(DateTime.now()));
    // A pending one is told apart by italic, orange text.
    TextStyle mark(TextStyle style) => pending
        ? style.copyWith(color: _kPendingColor, fontStyle: FontStyle.italic)
        : style;
    return Material(
      color: Colors.white,
      child: Column(
        children: [
          InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 6, 16, 6),
              child: Row(
                children: [
                  IconButton(
                    onPressed: scheduled ? onTap : onClearedTap,
                    icon: Icon(
                      scheduled ? Icons.repeat : statusIcon,
                      color: !scheduled
                          ? statusColor
                          : pending
                          ? _kPendingColor
                          : Colors.blueGrey.shade400,
                      size: 22,
                    ),
                    tooltip: !scheduled
                        ? '${status[0].toUpperCase()}${status.substring(1)}'
                        : pending
                        ? '${repeatLabel!} · προς καταχώρηση'
                        : repeatLabel,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          transaction.payee.isEmpty ? '—' : transaction.payee,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mark(
                            const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                              color: Color(0xFF102A43),
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mark(
                            TextStyle(
                              color: Colors.blueGrey.shade600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        if (memo.isNotEmpty)
                          Text(
                            memo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: mark(
                              TextStyle(
                                color: Colors.blueGrey.shade400,
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (hasImage)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.image_outlined,
                        size: 18,
                        color: Colors.blueGrey.shade400,
                      ),
                    ),
                  const SizedBox(width: 10),
                  Text(
                    currency.format(fromCents(net)),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      fontStyle: pending ? FontStyle.italic : null,
                      color: net < 0
                          ? const Color(0xFF102A43)
                          : const Color(0xFF16803C),
                    ),
                  ),
                  if (parts != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: expanded ? 'Σύμπτυξη' : 'Ανάπτυξη',
                      onPressed: onToggleExpand,
                      icon: Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        color: Colors.blueGrey.shade500,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (parts != null && expanded)
            for (final part in parts) _splitChild(part),
        ],
      ),
    );
  }

  Widget _splitChild(Transaction part) {
    final label = part.category.isEmpty
        ? (part.payee.isEmpty ? 'Χωρίς κατηγορία' : part.payee)
        : part.category;
    return Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.fromLTRB(56, 6, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF334E68),
                  ),
                ),
                if (part.memo.isNotEmpty)
                  Text(
                    part.memo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.blueGrey.shade400,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            currency.format(fromCents(part.netCents)),
            style: TextStyle(
              fontSize: 14,
              color: part.netCents < 0
                  ? const Color(0xFF102A43)
                  : const Color(0xFF16803C),
            ),
          ),
        ],
      ),
    );
  }
}

/// Account picker and balances above the phone transaction list.
class _MobileAccountHeader extends StatelessWidget {
  const _MobileAccountHeader({
    required this.account,
    required this.accounts,
    required this.currency,
    required this.clearedCents,
    required this.workingCents,
    required this.onAccountChanged,
  });

  final String? account;
  final List<String> accounts;
  final NumberFormat currency;
  final int clearedCents;
  final int workingCents;
  final ValueChanged<String?> onAccountChanged;

  @override
  Widget build(BuildContext context) {
    Widget metric(String label, int cents, {bool emphasized = false}) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  currency.format(fromCents(cents)),
                  style: TextStyle(
                    fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
                    fontSize: emphasized ? 18 : 15,
                    color: const Color(0xFF102A43),
                  ),
                ),
              ),
            ],
          ),
        );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonHideUnderline(
              child: DropdownButton<String?>(
                value: account,
                isExpanded: true,
                style: Theme.of(context).textTheme.titleLarge!.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF102A43),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Όλοι οι λογαριασμοί'),
                  ),
                  for (final name in accounts)
                    DropdownMenuItem<String?>(
                      value: name,
                      child: Text(name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: onAccountChanged,
              ),
            ),
            if (account != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  metric('Working', workingCents, emphasized: true),
                  metric('Cleared', clearedCents),
                  metric('Uncleared', workingCents - clearedCents),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the phone editor returns.
sealed class _MobileEditResult {
  const _MobileEditResult();
}

class _MobileSaved extends _MobileEditResult {
  const _MobileSaved(this.transaction);
  final Transaction transaction;
}

class _MobileDeleted extends _MobileEditResult {
  const _MobileDeleted();
}

/// Copy the transaction as it was saved (see `_duplicateTransaction`).
class _MobileDuplicate extends _MobileEditResult {
  const _MobileDuplicate();
}

/// The choices of a long press on a phone row, and of a split's sheet.
enum _MobileRowAction { enterNow, duplicate, makeRepeating, delete }

/// Long press on a phone row: what the desktop's right click offers.
Future<_MobileRowAction?> _showMobileRowMenu(
  BuildContext context, {
  required bool canEnterNow,
}) => showModalBottomSheet<_MobileRowAction>(
  context: context,
  builder: (sheetContext) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canEnterNow)
          ListTile(
            leading: const Icon(Icons.check_circle_outline),
            title: const Text('Enter Now'),
            onTap: () => Navigator.pop(sheetContext, _MobileRowAction.enterNow),
          ),
        ListTile(
          leading: const Icon(Icons.copy_outlined),
          title: const Text('Αντιγραφή'),
          onTap: () => Navigator.pop(sheetContext, _MobileRowAction.duplicate),
        ),
        ListTile(
          leading: const Icon(Icons.repeat),
          title: const Text('Make Repeating…'),
          onTap: () =>
              Navigator.pop(sheetContext, _MobileRowAction.makeRepeating),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Διαγραφή'),
          onTap: () => Navigator.pop(sheetContext, _MobileRowAction.delete),
        ),
      ],
    ),
  ),
);

enum _MobileScheduledAction { enter, skip, edit, delete }

/// A tap on a scheduled row of the phone list.
Future<_MobileScheduledAction?> _showMobileScheduledMenu(
  BuildContext context, {
  required String title,
  required bool once,
}) => showModalBottomSheet<_MobileScheduledAction>(
  context: context,
  builder: (sheetContext) {
    Widget choice(_MobileScheduledAction action, IconData icon, String label) =>
        ListTile(
          leading: Icon(icon),
          title: Text(label),
          onTap: () => Navigator.pop(sheetContext, action),
        );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          choice(
            _MobileScheduledAction.enter,
            Icons.check_circle_outline,
            'Enter Now',
          ),
          choice(
            _MobileScheduledAction.skip,
            Icons.skip_next_outlined,
            once ? 'Skip (Delete)' : 'Skip This Occurrence',
          ),
          choice(
            _MobileScheduledAction.edit,
            Icons.edit_outlined,
            'Edit Scheduled…',
          ),
          choice(
            _MobileScheduledAction.delete,
            Icons.delete_outline,
            'Delete Scheduled',
          ),
        ],
      ),
    );
  },
);

const _noCategory = 'Category not needed';
final _transferPayee = RegExp(r'^Transfer\s*:\s*(.+)$', caseSensitive: false);

/// Full-screen form to add or edit one transaction on the phone.
class _MobileTransactionEditor extends StatefulWidget {
  const _MobileTransactionEditor({
    required this.initial,
    required this.isNew,
    required this.accounts,
    required this.payees,
    required this.categories,
    required this.onCreateCategory,
    required this.image,
    required this.onPickImage,
    this.onRemoveImage,
  });

  final Transaction initial;
  final bool isNew;
  final List<String> accounts;
  final List<String> payees;

  /// `Group: Name` labels.
  final List<String> categories;
  final _CreateCategory onCreateCategory;
  final Uint8List? image;

  /// Picks and stores an image for the transaction; returns its bytes.
  final Future<Uint8List?> Function()? onPickImage;

  /// Deletes the stored image after asking; returns whether it was deleted.
  final Future<bool> Function()? onRemoveImage;

  @override
  State<_MobileTransactionEditor> createState() =>
      _MobileTransactionEditorState();
}

class _MobileTransactionEditorState extends State<_MobileTransactionEditor> {
  late Transaction _draft = widget.initial;
  late final TextEditingController _amount;
  late final TextEditingController _memo;
  late bool _outflow = widget.initial.inflowCents == 0;
  late Uint8List? _image = widget.image;
  late final _categories = [...widget.categories];
  String? _amountError;

  bool get _isTransfer => _transferPayee.hasMatch(_draft.payee.trim());

  @override
  void initState() {
    super.initState();
    final cents = widget.initial.outflowCents + widget.initial.inflowCents;
    _amount = TextEditingController(
      text: cents == 0 ? '' : _formatAmountInput(fromCents(cents)),
    );
    _memo = TextEditingController(text: widget.initial.memo);
  }

  @override
  void dispose() {
    _dollarFields.remove(_amount);
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  String get _categoryLabel {
    if (_draft.category.isEmpty) return '';
    return _draft.categoryGroup.isEmpty
        ? _draft.category
        : '${_draft.categoryGroup}: ${_draft.category}';
  }

  void _setPayee(String payee) {
    final transfer = _transferPayee.hasMatch(payee.trim());
    setState(() {
      _draft = _draft.copyWith(
        payee: payee,
        category: transfer
            ? _noCategory
            : (_draft.category == _noCategory ? '' : null),
        categoryGroup: transfer || _draft.category == _noCategory ? '' : null,
      );
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _draft.date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _draft = _draft.copyWith(date: picked));
  }

  Future<void> _pickCategory() async {
    var choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _SearchablePicker(
        title: 'Κατηγορία',
        options: _categories,
        newLabel: _newCategoryLabel,
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.startsWith(_newCategoryOption)) {
      final label = await widget.onCreateCategory(
        choice.substring(_newCategoryOption.length),
        _draft.categoryGroup,
      );
      if (label == null || !mounted) return;
      if (!_categories.contains(label)) _categories.add(label);
      choice = label;
    }
    final picked = choice;
    final separator = picked.indexOf(':');
    setState(() {
      _draft = _draft.copyWith(
        categoryGroup: separator < 0
            ? ''
            : picked.substring(0, separator).trim(),
        category: separator < 0
            ? picked
            : picked.substring(separator + 1).trim(),
      );
    });
  }

  Future<void> _pickImage() async {
    final bytes = await widget.onPickImage?.call();
    if (bytes != null && mounted) setState(() => _image = bytes);
  }

  Future<void> _removeImage() async {
    final removed = await widget.onRemoveImage?.call() ?? false;
    if (removed && mounted) setState(() => _image = null);
  }

  void _convertAmount() =>
      _convertDollars(context, _amount, _draft.date, (_) {});

  void _save() {
    final text = _amount.text.trim();
    final parsed = text.isEmpty ? 0.0 : _parseAmountInput(text);
    if (parsed == null) {
      setState(() => _amountError = 'Μη έγκυρο ποσό');
      return;
    }
    final cents = toCents(parsed.abs());
    Navigator.pop(
      context,
      _MobileSaved(
        _draft.copyWith(
          memo: _memo.text.trim(),
          outflowCents: _outflow ? cents : 0,
          inflowCents: _outflow ? 0 : cents,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    Navigator.pop(context, const _MobileDeleted());
  }

  @override
  Widget build(BuildContext context) {
    final transferTargets = [
      for (final account in widget.accounts)
        if (account != _draft.account) 'Transfer : $account',
    ];
    final reconciled = _draft.cleared.toLowerCase() == 'reconciled';
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? 'Νέα συναλλαγή' : 'Συναλλαγή'),
        actions: [
          if (!widget.isNew) ...[
            IconButton(
              tooltip: 'Αντιγραφή',
              onPressed: () => Navigator.pop(context, const _MobileDuplicate()),
              icon: const Icon(Icons.copy_outlined),
            ),
            IconButton(
              tooltip: 'Διαγραφή',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _save,
            child: const Text('Αποθήκευση'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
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
            autofocus: widget.isNew,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              labelText: 'Ποσό',
              suffixText: '€',
              errorText: _amountError,
              // The number keyboard has no dollar sign.
              suffixIcon: IconButton(
                tooltip: 'Το ποσό είναι σε δολάρια',
                icon: const Icon(Icons.attach_money),
                onPressed: () {
                  if (!_amount.text.contains(r'$')) _amount.text += r'$';
                  _convertAmount();
                },
              ),
            ),
            onChanged: (_) {
              if (_amountError != null) setState(() => _amountError = null);
              _convertAmount();
            },
          ),
          const SizedBox(height: 12),
          if (widget.isNew)
            DropdownButtonFormField<String>(
              initialValue: widget.accounts.contains(_draft.account)
                  ? _draft.account
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Λογαριασμός'),
              items: [
                for (final account in widget.accounts)
                  DropdownMenuItem(value: account, child: Text(account)),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _draft = _draft.copyWith(account: value));
              },
            )
          else
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Λογαριασμός'),
              child: Text(_draft.account),
            ),
          const SizedBox(height: 12),
          _WithPayeeSearch(
            builder: (search) => Autocomplete<String>(
              initialValue: TextEditingValue(text: _draft.payee),
              optionsBuilder: (value) {
                final options = {...transferTargets, ...widget.payees};
                return search.options(options, value.text);
              },
              onSelected: _setPayee,
              fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
                  TextField(
                    controller: controller,
                    focusNode: focusNode,
                    decoration: const InputDecoration(labelText: 'Δικαιούχος'),
                    onChanged: _setPayee,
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
            InkWell(
              onTap: _pickCategory,
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Κατηγορία',
                  suffixIcon: Icon(Icons.arrow_drop_down),
                ),
                isEmpty: _categoryLabel.isEmpty,
                child: Text(_categoryLabel),
              ),
            ),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickDate,
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Ημερομηνία',
                suffixIcon: Icon(Icons.calendar_today_outlined),
              ),
              child: Text(
                DateFormat('EEEE d MMMM y', 'el_GR').format(_draft.date),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _memo,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Σημείωση'),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cleared'),
            subtitle: reconciled ? const Text('Reconciled') : null,
            value: _draft.cleared.toLowerCase() != 'uncleared',
            onChanged: reconciled
                ? null
                : (value) => setState(
                    () => _draft = _draft.copyWith(
                      cleared: value ? 'Cleared' : 'Uncleared',
                    ),
                  ),
          ),
          if (!widget.isNew) ...[
            const SizedBox(height: 8),
            if (_image != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(_image!, fit: BoxFit.contain),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: widget.onPickImage == null ? null : _pickImage,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(
                    _image == null ? 'Προσθήκη εικόνας' : 'Αλλαγή εικόνας',
                  ),
                ),
                if (_image != null && widget.onRemoveImage != null)
                  TextButton.icon(
                    onPressed: _removeImage,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Διαγραφή εικόνας'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom sheet with a search box over a list of [options].
class _SearchablePicker extends StatefulWidget {
  const _SearchablePicker({
    required this.title,
    required this.options,
    this.newLabel,
  });
  final String title;
  final List<String> options;

  /// Adds a first entry that pops [_newCategoryOption] and what was typed.
  final String? newLabel;

  @override
  State<_SearchablePicker> createState() => _SearchablePickerState();
}

class _SearchablePickerState extends State<_SearchablePicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final options = query.isEmpty
        ? widget.options
        : widget.options
              .where((option) => option.toLowerCase().contains(query))
              .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: widget.title,
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            if (widget.newLabel != null)
              ListTile(
                leading: const Icon(Icons.add_circle),
                title: Text(widget.newLabel!),
                onTap: () => Navigator.pop(
                  context,
                  '$_newCategoryOption${_query.trim()}',
                ),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: options.length,
                itemBuilder: (context, index) => ListTile(
                  title: Text(options[index]),
                  onTap: () => Navigator.pop(context, options[index]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Read-only view of a split's parts on the phone.
class _MobileSplitSheet extends StatelessWidget {
  const _MobileSplitSheet({
    required this.parts,
    required this.currency,
    required this.onEnterNow,
    required this.onDuplicate,
    required this.onMakeRepeating,
    required this.onDelete,
  });
  final List<Transaction> parts;
  final NumberFormat currency;

  /// Null when the split cannot be entered now, or made repeating.
  final VoidCallback? onEnterNow;
  final VoidCallback onDuplicate;
  final VoidCallback? onMakeRepeating;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final total = parts.fold<int>(0, (sum, part) => sum + part.netCents);
    final first = parts.first;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text(
              first.payee.isEmpty ? 'Split' : first.payee,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              '${DateFormat('dd/MM/yyyy').format(first.date)} · '
              '${first.account}',
            ),
            trailing: Text(
              currency.format(fromCents(total)),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final part in parts)
                  ListTile(
                    dense: true,
                    title: Text(
                      part.category.isEmpty ? 'Χωρίς κατηγορία' : part.category,
                    ),
                    subtitle: part.memo.isEmpty ? null : Text(part.memo),
                    trailing: Text(currency.format(fromCents(part.netCents))),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Η επεξεργασία των splits γίνεται από τον υπολογιστή.',
              style: TextStyle(color: Colors.blueGrey.shade500, fontSize: 12),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
            child: Wrap(
              children: [
                if (onEnterNow != null)
                  TextButton.icon(
                    onPressed: onEnterNow,
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Enter Now'),
                  ),
                TextButton.icon(
                  onPressed: onDuplicate,
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('Αντιγραφή'),
                ),
                if (onMakeRepeating != null)
                  TextButton.icon(
                    onPressed: onMakeRepeating,
                    icon: const Icon(Icons.repeat),
                    label: const Text('Make Repeating…'),
                  ),
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Διαγραφή'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
