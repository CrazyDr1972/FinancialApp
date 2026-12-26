part of '../main.dart';

/// What will be entered for one bank line: the merchant and the parts (one
/// for a plain transaction).
class _BankDraft {
  const _BankDraft(
    this.payee,
    this.parts, {
    this.totalCents,
    this.createFollowing = true,
  });

  /// What the editor says about instalments: the total of the purchase and
  /// whether to make the later ones.
  final int? totalCents;
  final bool createFollowing;
  final String payee;
  final List<BankPart> parts;
  bool get isSplit => parts.length > 1;
}

/// The fields of one part while it is being edited.
class _BankPartFields {
  _BankPartFields(BankPart part)
    : payee = TextEditingController(text: part.payee),
      category = TextEditingController(
        text: part.categoryGroup.isEmpty
            ? part.category
            : '${part.categoryGroup}: ${part.category}',
      ),
      memo = TextEditingController(text: part.memo),
      written = part.memo,
      shown = part.memo,
      amount = TextEditingController(
        text: part.cents == 0 ? '' : _formatAmountInput(fromCents(part.cents)),
      );

  final TextEditingController payee;
  final TextEditingController category;
  final TextEditingController memo;
  final TextEditingController amount;
  final payeeFocus = FocusNode();
  final categoryFocus = FocusNode();

  /// The part's own memo, and the one the field was filled with (what would
  /// be entered); a field left as filled keeps [written], so that the default
  /// still follows the merchant and the split.
  final String written;
  String shown;

  String get typedMemo =>
      memo.text.trim() == shown.trim() ? written : memo.text.trim();

  /// The typed amount in cents (0 when empty, null when not a number).
  int? get cents {
    if (amount.text.trim().isEmpty) return 0;
    final parsed = _parseAmountInput(amount.text);
    return parsed == null ? null : toCents(parsed);
  }

  void dispose() {
    payee.dispose();
    category.dispose();
    memo.dispose();
    amount.dispose();
    payeeFocus.dispose();
    categoryFocus.dispose();
  }
}

/// A text field that suggests from [options].
class _SuggestField extends StatelessWidget {
  const _SuggestField({
    required this.controller,
    required this.focusNode,
    required this.options,
    required this.label,
    this.onSelected,
    this.onBrowse,
    this.onNew,
    this.dense = true,
  });

  /// Opens the full list (the suggestions only show what matches the text).
  final VoidCallback? onBrowse;

  final TextEditingController controller;
  final FocusNode focusNode;
  final List<String> options;
  final String label;
  final VoidCallback? onSelected;

  /// For a category field: adds a "new category" entry, which calls this
  /// with what was typed and puts the returned label in the field.
  final Future<String?> Function(String typed)? onNew;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    var typed = controller.text;
    return _WithPayeeSearch(
      builder: (search) =>
          _autocomplete(() => typed, (value) => typed = value, search),
    );
  }

  Widget _autocomplete(
    String Function() typed,
    ValueChanged<String> setTyped,
    _PayeeSearch search,
  ) => RawAutocomplete<String>(
    textEditingController: controller,
    focusNode: focusNode,
    displayStringForOption: (option) =>
        option == _newCategoryOption ? typed() : option,
    optionsBuilder: (value) {
      setTyped(value.text);
      final query = value.text.trim().toLowerCase();
      // Without "new category" this is a payee field.
      if (onNew == null) return search.options(options, value.text);
      return [
        ...options
            .where((option) => option.toLowerCase().contains(query))
            .take(50),
        _newCategoryOption,
      ];
    },
    onSelected: (value) async {
      if (value != _newCategoryOption) {
        onSelected?.call();
        return;
      }
      final text = typed();
      final label = await onNew!(
        options.contains(text)
            ? ''
            : text.substring(text.indexOf(':') + 1).trim(),
      );
      if (label != null) controller.text = label;
    },
    fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
        TextField(
          controller: controller,
          focusNode: focusNode,
          onSubmitted: (_) {
            if (!search.pending) onFieldSubmitted();
          },
          decoration: InputDecoration(
            labelText: label,
            isDense: dense,
            suffixIcon: onBrowse == null
                ? null
                : IconButton(
                    tooltip: 'Όλη η λίστα',
                    icon: const Icon(Icons.arrow_drop_down),
                    onPressed: onBrowse,
                  ),
          ),
        ),
    optionsViewBuilder: (context, onSelected, options) => onNew != null
        ? _CategoryOptions(options: options.toList(), onSelected: onSelected)
        : Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 220,
                  maxWidth: 360,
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
  );
}

/// Edits what one bank line becomes: merchant, plain or split, and the parts.
class _BankLineDialog extends StatefulWidget {
  const _BankLineDialog({
    required this.line,
    required this.initial,
    required this.suggest,
    required this.payees,
    required this.categories,
    required this.onCreateCategory,
    required this.currency,
    required this.dateFormat,
    required this.totalCents,
    required this.following,
    required this.createFollowing,
  });

  final int totalCents;
  final List<int> following;
  final bool createFollowing;

  final BankLine line;
  final _BankDraft initial;
  final List<BankPart> Function(BankLine line, String payee, {bool? split})
  suggest;
  final List<String> payees;
  final List<String> Function() categories;
  final _CreateCategory onCreateCategory;
  final NumberFormat currency;
  final DateFormat dateFormat;

  @override
  State<_BankLineDialog> createState() => _BankLineDialogState();
}

class _BankLineDialogState extends State<_BankLineDialog> {
  late final _payee = TextEditingController(text: widget.initial.payee);
  final _payeeFocus = FocusNode();
  late String _lastPayee = widget.initial.payee;

  /// The split's memo, written into every part.
  final _memo = TextEditingController();

  late final _total = TextEditingController(
    text: _formatAmountInput(fromCents(widget.totalCents)),
  );
  late bool _createFollowing = widget.createFollowing;

  int? get _totalCents {
    final parsed = _parseAmountInput(_total.text);
    return parsed == null ? null : toCents(parsed);
  }

  late final List<_BankPartFields> _parts = [
    for (final part in widget.initial.parts) _BankPartFields(part),
  ];

  /// Parts taken off the screen; disposed with the dialog, since their fields
  /// are still attached until the next frame.
  final _removed = <_BankPartFields>[];
  String? _error;

  bool get _split => _parts.length > 1;

  int get _remaining =>
      widget.line.cents -
      _parts.fold<int>(0, (sum, part) => sum + (part.cents ?? 0));

  /// Fills the memo fields the user has not changed with what will be
  /// entered. Call after the parts or a merchant change.
  void _refreshMemos() {
    final parts = [
      for (final fields in _parts)
        BankPart(
          payee: _split ? fields.payee.text.trim() : _lastPayee,
          memo: fields.written,
          cents: fields.cents ?? 0,
        ),
    ];
    for (var i = 0; i < _parts.length; i++) {
      final fields = _parts[i];
      final next = bankMemo(
        widget.line,
        parts,
        parts[i],
        totalCents: _totalCents,
      );
      if (fields.memo.text == fields.shown) fields.memo.text = next;
      fields.shown = next;
    }
  }

  @override
  void initState() {
    super.initState();
    _refreshMemos();
    _payeeFocus.addListener(() {
      if (!_payeeFocus.hasFocus) _payeeChanged();
    });
  }

  @override
  void dispose() {
    _payee.dispose();
    _payeeFocus.dispose();
    _memo.dispose();
    _total.dispose();
    for (final part in [..._parts, ..._removed]) {
      part.dispose();
    }
    super.dispose();
  }

  void _replaceParts(List<BankPart> parts) {
    _removed.addAll(_parts);
    _parts
      ..clear()
      ..addAll([for (final part in parts) _BankPartFields(part)]);
  }

  /// Parts paid to the old merchant follow the new one.
  void _renameParts(String payee) {
    for (final part in _parts) {
      if (part.payee.text.trim() == _lastPayee) part.payee.text = payee;
    }
    _lastPayee = payee;
  }

  /// A known merchant brings the shape of its latest transaction.
  void _payeeChanged() {
    final payee = _payee.text.trim();
    if (!mounted || payee.isEmpty || payee == _lastPayee) return;
    setState(() {
      final suggested = widget.suggest(widget.line, payee);
      if (suggested.length > 1 || suggested.single.category.isNotEmpty) {
        _replaceParts(suggested);
        _lastPayee = payee;
      } else {
        _renameParts(payee);
      }
      _refreshMemos();
    });
  }

  Future<void> _browsePayees() async {
    final payee = await showDialog<String>(
      context: context,
      builder: (context) =>
          _PayeePickerDialog(payees: widget.payees, current: _payee.text),
    );
    if (payee == null || !mounted) return;
    _payee.text = payee;
    _payeeChanged();
  }

  /// A marketplace's split starts shared out equally.
  void _shareEqually() {
    if (!isMarketplace(_lastPayee)) return;
    final amounts = allocateCents(widget.line.cents, [
      for (final _ in _parts) 1,
    ]);
    for (var i = 0; i < _parts.length; i++) {
      _parts[i].amount.text = _formatAmountInput(fromCents(amounts[i]));
    }
  }

  void _setSplit(bool split) {
    // A payee just typed brings its categories first.
    _payeeChanged();
    setState(() {
      _error = null;
      if (split) {
        final suggested = widget.suggest(widget.line, _lastPayee, split: true);
        if (suggested.length > 1) {
          _replaceParts(suggested);
        } else {
          _parts.add(_BankPartFields(BankPart(payee: _lastPayee, cents: 0)));
          _shareEqually();
        }
      } else {
        _removed.addAll(_parts.skip(1));
        _parts.removeRange(1, _parts.length);
        _parts.first.amount.text = _formatAmountInput(
          fromCents(widget.line.cents),
        );
        if (_parts.first.category.text.isEmpty) {
          final plain = widget.suggest(widget.line, _lastPayee, split: false);
          _replaceParts(plain);
        }
      }
      _refreshMemos();
    });
  }

  void _addPart() {
    setState(() {
      _parts.add(
        _BankPartFields(
          BankPart(payee: _lastPayee, cents: _remaining, memo: _memo.text),
        ),
      );
      _shareEqually();
      _refreshMemos();
    });
  }

  void _removePart(_BankPartFields part) {
    setState(() {
      _parts.remove(part);
      _removed.add(part);
      if (!_split) {
        _parts.first.amount.text = _formatAmountInput(
          fromCents(widget.line.cents),
        );
      }
      _refreshMemos();
    });
  }

  void _save() {
    final payee = _payee.text.trim();
    if (payee.isEmpty) {
      setState(() => _error = 'Συμπληρώστε έμπορο / δικαιούχο.');
      return;
    }
    if (payee != _lastPayee) _renameParts(payee);
    final total = widget.line.installment == null ? null : _totalCents;
    if (widget.line.installment != null &&
        (total == null || total < widget.line.cents)) {
      setState(() => _error = 'Συμπληρώστε το σύνολο της αγοράς.');
      return;
    }
    final parts = <BankPart>[];
    for (final fields in _parts) {
      final label = fields.category.text.trim();
      if (label.isNotEmpty && !widget.categories().contains(label)) {
        setState(() => _error = 'Επιλέξτε κατηγορία από τη λίστα: «$label».');
        return;
      }
      final cents = _split ? fields.cents : widget.line.cents;
      if (cents == null || cents == 0) {
        setState(() => _error = 'Κάθε μέρος χρειάζεται έγκυρο ποσό.');
        return;
      }
      final partPayee = _split ? fields.payee.text.trim() : payee;
      final separator = label.indexOf(':');
      parts.add(
        BankPart(
          payee: partPayee.isEmpty ? payee : partPayee,
          cents: cents,
          categoryGroup: separator < 0
              ? ''
              : label.substring(0, separator).trim(),
          category: separator < 0
              ? label
              : label.substring(separator + 1).trim(),
          memo: fields.typedMemo,
        ),
      );
    }
    if (_split && _remaining != 0) {
      setState(
        () => _error = 'Τα μέρη πρέπει να δίνουν ακριβώς το ποσό της γραμμής.',
      );
      return;
    }
    Navigator.pop(
      context,
      _BankDraft(
        payee,
        parts,
        totalCents: total,
        createFollowing: _createFollowing,
      ),
    );
  }

  Widget _buildPart(_BankPartFields part) => Padding(
    key: ObjectKey(part),
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_split) ...[
          Expanded(
            flex: 3,
            child: _SuggestField(
              controller: part.payee,
              focusNode: part.payeeFocus,
              options: widget.payees,
              label: 'Δικαιούχος',
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          flex: 4,
          child: _SuggestField(
            controller: part.category,
            focusNode: part.categoryFocus,
            options: widget.categories(),
            label: 'Κατηγορία',
            onNew: (typed) async {
              final label = await widget.onCreateCategory(
                typed,
                _groupOfLabel(part.category.text),
              );
              // So that the other parts offer it too.
              if (mounted) setState(() {});
              return label;
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 4,
          child: TextField(
            controller: part.memo,
            decoration: const InputDecoration(
              labelText: 'Σημείωση',
              isDense: true,
            ),
          ),
        ),
        if (_split) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 100,
            child: TextField(
              controller: part.amount,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                labelText: 'Ποσό',
                isDense: true,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Αφαίρεση μέρους',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => _removePart(part),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      '${widget.dateFormat.format(widget.line.date)}  ·  '
      '${widget.currency.format(fromCents(widget.line.cents))}',
    ),
    content: SizedBox(
      width: 820,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.line.description,
              style: TextStyle(color: Colors.blueGrey.shade600),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _SuggestField(
                    controller: _payee,
                    focusNode: _payeeFocus,
                    options: widget.payees,
                    label: 'Έμπορος / Δικαιούχος',
                    onSelected: _payeeChanged,
                    onBrowse: _browsePayees,
                  ),
                ),
                const SizedBox(width: 12),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Απλή')),
                    ButtonSegment(value: true, label: Text('Split')),
                  ],
                  selected: {_split},
                  onSelectionChanged: (value) => _setSplit(value.single),
                ),
              ],
            ),
            if (_split) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _memo,
                onChanged: (value) {
                  for (final part in _parts) {
                    part.memo.text = value.isEmpty ? part.shown : value;
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Σημείωση για όλα τα μέρη',
                  isDense: true,
                ),
              ),
            ],
            if (widget.line.installment != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  SizedBox(
                    width: 180,
                    child: TextField(
                      controller: _total,
                      textAlign: TextAlign.right,
                      onChanged: (_) => setState(_refreshMemos),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Σύνολο αγοράς',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (widget.following.isNotEmpty) ...[
                    Checkbox(
                      value: _createFollowing,
                      onChanged: (value) =>
                          setState(() => _createFollowing = value ?? false),
                    ),
                    Flexible(
                      child: Text(
                        'Δημιουργία των ${widget.following.length} επόμενων '
                        'δόσεων (${widget.following.first}–'
                        '${widget.following.last})',
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 16),
            for (final part in _parts) _buildPart(part),
            if (_split)
              Row(
                children: [
                  TextButton.icon(
                    onPressed: _addPart,
                    icon: const Icon(Icons.add),
                    label: const Text('Μέρος'),
                  ),
                  const Spacer(),
                  Text(
                    'Υπόλοιπο προς κατανομή: '
                    '${widget.currency.format(fromCents(_remaining))}',
                    style: TextStyle(
                      color: _remaining == 0
                          ? null
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('OK')),
    ],
  );
}

/// Picks one of the existing payees (or a new name typed in the search box).
class _PayeePickerDialog extends StatefulWidget {
  const _PayeePickerDialog({required this.payees, required this.current});

  final List<String> payees;
  final String current;

  @override
  State<_PayeePickerDialog> createState() => _PayeePickerDialogState();
}

class _PayeePickerDialogState extends State<_PayeePickerDialog> {
  String _query = '';

  List<String> get _matches {
    final query = uppercaseWithoutGreekTones(_query.trim());
    return [
      for (final payee in widget.payees)
        if (uppercaseWithoutGreekTones(payee).contains(query)) payee,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches;
    final typed = _query.trim();
    final isNew = typed.isNotEmpty && !widget.payees.contains(typed);
    return AlertDialog(
      title: const Text('Έμπορος / Δικαιούχος'),
      content: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Αναζήτηση',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) => setState(() => _query = value),
              // Enter takes the first match, else the typed name.
              onSubmitted: (_) {
                if (matches.isNotEmpty) {
                  Navigator.pop(context, matches.first);
                } else if (typed.isNotEmpty) {
                  Navigator.pop(context, typed);
                }
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: matches.length + (isNew ? 1 : 0),
                itemBuilder: (context, index) {
                  final payee = index < matches.length ? matches[index] : typed;
                  return ListTile(
                    dense: true,
                    selected: payee == widget.current,
                    title: Text(
                      index < matches.length ? payee : 'Νέος: $payee',
                    ),
                    onTap: () => Navigator.pop(context, payee),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
