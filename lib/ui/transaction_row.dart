part of '../main.dart';

class _TransactionDisplayRow {
  _TransactionDisplayRow(
    this.transaction, {
    this.children,
    this.childOnly = false,
    this.collapsed = false,
    this.splitKey,
    this.mergedWith,
    this.repeatLabel,
  });

  /// Set for a scheduled transaction's upcoming row: how often it repeats.
  final String? repeatLabel;

  /// A scheduled row whose date has come: it waits to be entered.
  bool get isPending =>
      repeatLabel != null && !transaction.date.isAfter(DateTime.now());

  /// The inflow side of a transfer shown on this (outflow) row.
  final Transaction? mergedWith;
  final Transaction transaction;
  final List<Transaction>? children;
  final bool childOnly;
  final bool collapsed;
  final String? splitKey;

  bool get isChild => childOnly;
  bool get isSplit => children != null;

  DataRow toDataRow({
    required List<double> columnWidths,
    required NumberFormat currency,
    required DateFormat dateFormat,
    required ValueChanged<Transaction> onStatusChanged,
    required ValueChanged<Transaction> onFlagPressed,
    required Map<Transaction, Uint8List> transactionImages,
    required ValueChanged<Transaction> onImageDoubleTap,
    required Future<bool> Function(Transaction) onImageDelete,
    required void Function(Offset, Transaction, List<Transaction>?)
    onContextMenu,
    required Transaction? editingTransaction,
    required String? editingSplitKey,
    required ValueChanged<Transaction> onEditChanged,
    required VoidCallback onEditSave,
    required VoidCallback onEditCancel,
    required bool highlightEditing,
    required List<String> availableCategories,
    required _CreateCategory onCreateCategory,
    required List<String> availablePayees,
    required void Function(List<Transaction>, double) onEditSplitAmount,
    required bool isNewTransaction,
    required VoidCallback? onNewDatePressed,
    required VoidCallback? onNewCategoryPressed,
    required bool selected,
    required ValueChanged<bool> onSelected,
    required bool enabled,
    required VoidCallback? onSplitToggled,
    required int editVersion,
    bool readOnly = false,
  }) {
    // While a row is edited, build it from the draft so that each field's
    // change starts from the other fields' edits, not the saved values.
    final transaction = editingTransaction == this.transaction
        ? editingTransaction!
        : this.transaction;
    final editing =
        editingTransaction == transaction ||
        (editingSplitKey != null && editingSplitKey == splitKey);
    Widget editor(
      String value,
      ValueChanged<String> onChanged, {
      TextAlign textAlign = TextAlign.left,
      bool autofocus = false,
    }) => TextFormField(
      initialValue: value,
      autofocus: autofocus,
      textAlign: textAlign,
      style: const TextStyle(fontSize: 13, color: Color(0xFF102A43)),
      onChanged: onChanged,
      onFieldSubmitted: (_) => onEditSave(),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      ),
    );
    // A row is either an outflow or an inflow. Outside splits, typing in one
    // amount column sets it and empties the other. In a split (its total
    // and its parts) the typed amount is netted against the other column
    // once the cell is left: outflow 60,00 and inflow 10,00 make an outflow
    // of 50,00 (see [commitSplitAmount]).
    final splitRow = isSplit || isChild;
    void updateColumnAmount(String value, bool outflowColumn) {
      final parsed = value.trim().isEmpty ? 0.0 : _parseAmountInput(value);
      if (parsed == null) return;
      final cents = toCents(parsed.abs());
      if (splitRow) {
        final current = outflowColumn
            ? transaction.outflowCents
            : transaction.inflowCents;
        _splitAmountTyped.value = cents != current;
        return;
      }
      onEditChanged(
        transaction.copyWith(
          outflowCents: outflowColumn ? cents : 0,
          inflowCents: outflowColumn ? 0 : cents,
        ),
      );
    }

    void commitSplitAmount(String value, bool outflowColumn) {
      _splitAmountTyped.value = false;
      final parsed = value.trim().isEmpty ? 0.0 : _parseAmountInput(value);
      if (parsed == null) return;
      final typed = toCents(parsed.abs());
      // Positive: outflow; negative: inflow.
      final net = outflowColumn
          ? typed - transaction.inflowCents
          : transaction.outflowCents - typed;
      if (children != null) {
        // The new total is then shared out equally among the parts.
        onEditSplitAmount(children!, fromCents(net));
      } else {
        onEditChanged(
          transaction.copyWith(
            outflowCents: net > 0 ? net : 0,
            inflowCents: net < 0 ? -net : 0,
          ),
        );
      }
    }

    String editAmount(double value) =>
        value == 0 ? '' : _formatAmountInput(value);
    Widget displayAmount(double value, Color color) => value == 0
        ? const SizedBox.shrink()
        : Align(
            alignment: Alignment.centerRight,
            child: Text(
              currency.format(value),
              textAlign: TextAlign.right,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          );
    final category = transaction.categoryGroup.isEmpty
        ? transaction.category
        : '${transaction.categoryGroup}: ${transaction.category}';
    void setCategory(String label) {
      final separator = label.indexOf(':');
      onEditChanged(
        transaction.copyWith(
          categoryGroup: separator < 0
              ? ''
              : label.substring(0, separator).trim(),
          category: separator < 0
              ? label
              : label.substring(separator + 1).trim(),
        ),
      );
    }

    Widget categoryEditor() {
      // What was typed, offered as the name of a new category.
      var typed = category;
      var adding = false;
      TextEditingController? field;
      return Autocomplete<String>(
        initialValue: TextEditingValue(text: category),
        displayStringForOption: (option) =>
            option == _newCategoryOption ? typed : option,
        optionsBuilder: (value) {
          typed = value.text;
          // A hidden one in the field does not filter the list.
          final query = _isHiddenCategory(typed) ? '' : typed.toLowerCase();
          return [
            ...availableCategories.where(
              (item) => item.toLowerCase().contains(query),
            ),
            _newCategoryOption,
          ];
        },
        onSelected: (value) async {
          if (value != _newCategoryOption) {
            setCategory(value);
            return;
          }
          adding = true;
          final label = await onCreateCategory(
            availableCategories.contains(typed)
                ? ''
                : typed.substring(typed.indexOf(':') + 1).trim(),
            transaction.categoryGroup,
          );
          if (label == null) return;
          field?.text = label;
          setCategory(label);
        },
        optionsViewBuilder: (context, onSelected, options) =>
            _CategoryOptions(options: options.toList(), onSelected: onSelected),
        fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
          field = controller;
          return TextField(
            controller: controller,
            focusNode: focusNode,
            onSubmitted: (_) {
              // Enter picks the highlighted suggestion, then saves; not
              // when it opened the new category dialog.
              adding = false;
              if (!_isHiddenCategory(controller.text)) onFieldSubmitted();
              if (!adding) onEditSave();
            },
            style: const TextStyle(fontSize: 13, color: Color(0xFF102A43)),
            onChanged: (value) =>
                onEditChanged(transaction.copyWith(category: value)),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              constraints: BoxConstraints(minHeight: 0, maxHeight: 28),
              suffixIconConstraints: BoxConstraints.tightFor(
                width: 24,
                height: 24,
              ),
              suffixIcon: Icon(Icons.arrow_drop_down, size: 18),
            ),
          );
        },
      );
    }

    final row = DataRow(
      color: MaterialStateProperty.resolveWith((states) {
        if (editing || highlightEditing) {
          return const Color(0xFFDAD9FF);
        }
        if (states.contains(MaterialState.selected)) {
          return const Color(0xFFE7E7FF);
        }
        return null;
      }),
      selected: selected,
      onSelectChanged: enabled ? (value) => onSelected(value ?? false) : null,
      cells: [
        DataCell(
          SizedBox(
            width: columnWidths[0],
            child: _TransactionFlagIcon(
              flag: transaction.flag,
              onPressed: readOnly ? null : () => onFlagPressed(transaction),
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[1],
            child: _TransactionImageCell(
              bytes: transactionImages[transaction],
              onDoubleTap: readOnly
                  ? null
                  : () => onImageDoubleTap(transaction),
              onDelete: () => onImageDelete(transaction),
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[2],
            child: editing && !isChild && onNewDatePressed != null
                ? InkWell(
                    onTap: onNewDatePressed,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        constraints: BoxConstraints(
                          minHeight: 0,
                          maxHeight: 28,
                        ),
                        suffixIconConstraints: BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        suffixIcon: Icon(Icons.arrow_drop_down, size: 18),
                      ),
                      child: Text(dateFormat.format(transaction.date)),
                    ),
                  )
                : editing && !isChild
                ? editor(dateFormat.format(transaction.date), (value) {
                    final parsed = DateTime.tryParse(
                      value.split('/').reversed.join('-'),
                    );
                    if (parsed != null) {
                      onEditChanged(transaction.copyWith(date: parsed));
                    }
                  })
                : Row(
                    children: [
                      Flexible(
                        child: _CellText(
                          isChild ? '' : dateFormat.format(transaction.date),
                        ),
                      ),
                      if (repeatLabel != null && !isChild) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: isPending
                              ? '${repeatLabel!} · προς καταχώρηση'
                              : repeatLabel!,
                          child: Icon(
                            Icons.repeat,
                            size: 16,
                            color: isPending
                                ? _kPendingColor
                                : const Color(0xFF52667A),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[3],
            child: editing
                ? _PayeeField(
                    // Recreated only when the payee is set from outside the
                    // field (e.g. picking a transfer), not on every keystroke.
                    key: ValueKey('payee-${transaction.id}-$editVersion'),
                    payee: transaction.payee,
                    payees: availablePayees,
                    // Focus the edited row so Enter/Esc work right away.
                    autofocus: !isChild,
                    onChanged: (value) =>
                        onEditChanged(transaction.copyWith(payee: value)),
                    onSubmitted: onEditSave,
                  )
                : _CellText(
                    mergedWith != null
                        ? '${transferTargetOf(transaction.payee)} ⟷ '
                              '${transferTargetOf(mergedWith!.payee)}'
                        : transaction.payee.isEmpty
                        ? 'Χωρίς όνομα'
                        : transaction.payee,
                  ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[4],
            child: editing && isNewTransaction && !isSplit
                ? InkWell(
                    onTap: onNewCategoryPressed,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        constraints: BoxConstraints(
                          minHeight: 0,
                          maxHeight: 28,
                        ),
                        suffixIconConstraints: BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        suffixIcon: Icon(Icons.arrow_drop_down, size: 18),
                      ),
                      child: Text(
                        category.isEmpty ? 'category' : category,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                : editing
                ? categoryEditor()
                : Row(
                    children: [
                      if (isSplit)
                        GestureDetector(
                          onTap: onSplitToggled,
                          child: Icon(
                            collapsed ? Icons.chevron_right : Icons.expand_more,
                            size: 18,
                          ),
                        ),
                      Expanded(child: _CellText(category)),
                    ],
                  ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[5],
            child: editing
                ? editor(
                    transaction.memo,
                    (value) => onEditChanged(transaction.copyWith(memo: value)),
                  )
                : _CellText(_displaySplitMemo(transaction.memo)),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[6],
            child: editing
                ? _AmountEditor(
                    date: transaction.date,
                    initialValue: editAmount(transaction.outflow),
                    onChanged: (value) => updateColumnAmount(value, true),
                    onCommitted: splitRow
                        ? (value) => commitSplitAmount(value, true)
                        : null,
                    onSubmitted: onEditSave,
                  )
                : displayAmount(transaction.outflow, const Color(0xFFD45D4C)),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[7],
            child: editing
                ? _AmountEditor(
                    date: transaction.date,
                    initialValue: editAmount(transaction.inflow),
                    onChanged: (value) => updateColumnAmount(value, false),
                    onCommitted: splitRow
                        ? (value) => commitSplitAmount(value, false)
                        : null,
                    onSubmitted: onEditSave,
                  )
                : displayAmount(
                    mergedWith != null
                        ? transaction.outflow
                        : transaction.inflow,
                    const Color(0xFF2D8A5F),
                  ),
          ),
        ),
        DataCell(
          SizedBox(
            width: columnWidths[8],
            child: editing
                ? const SizedBox.shrink()
                : _TransactionStatusIcon(
                    status: transaction.cleared,
                    onPressed: () => onStatusChanged(transaction),
                    enabled: enabled,
                  ),
          ),
        ),
      ],
    );
    if (!isPending) return row;
    return DataRow(
      color: row.color,
      selected: row.selected,
      onSelectChanged: row.onSelectChanged,
      cells: [for (final cell in row.cells) DataCell(_pendingText(cell.child))],
    );
  }
}

const _kPendingColor = Color(0xFFB25E09);

/// A pending row's text: italic, and orange where it has no colour of its own.
Widget _pendingText(Widget child) => DefaultTextStyle.merge(
  style: const TextStyle(fontStyle: FontStyle.italic, color: _kPendingColor),
  child: child,
);

/// The payee cell of an edited row: lists the earlier payees that contain
/// what is typed.
class _PayeeField extends StatefulWidget {
  const _PayeeField({
    super.key,
    required this.payee,
    required this.payees,
    required this.autofocus,
    required this.onChanged,
    required this.onSubmitted,
  });
  final String payee;
  final List<String> payees;
  final bool autofocus;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  State<_PayeeField> createState() => _PayeeFieldState();
}

class _PayeeFieldState extends State<_PayeeField> {
  late final String _initial = widget.payee;
  final _search = _PayeeSearch();
  bool _typed = false;

  @override
  void dispose() {
    _search.reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Autocomplete<String>(
    initialValue: TextEditingValue(text: _initial),
    optionsBuilder: (value) {
      if (value.text != _initial) _typed = true;
      // No list until something is typed: Enter on an untouched payee must
      // save it, not pick a longer name that contains it.
      if (!_typed && _initial.isNotEmpty) return const Iterable.empty();
      return _search.options(widget.payees, value.text);
    },
    onSelected: widget.onChanged,
    fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
        TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: widget.autofocus,
          onSubmitted: (_) {
            // Enter picks the highlighted suggestion, then saves; while the
            // list is not up to date, it saves what was typed.
            if (!_search.pending) onFieldSubmitted();
            widget.onSubmitted();
          },
          style: const TextStyle(fontSize: 13, color: Color(0xFF102A43)),
          onChanged: widget.onChanged,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            constraints: BoxConstraints(minHeight: 0, maxHeight: 28),
            suffixIconConstraints: BoxConstraints.tightFor(
              width: 24,
              height: 24,
            ),
            suffixIcon: Icon(Icons.arrow_drop_down, size: 18),
          ),
        ),
  );
}

class _AmountEditor extends StatefulWidget {
  const _AmountEditor({
    required this.date,
    required this.initialValue,
    required this.onChanged,
    required this.onSubmitted,
    this.onCommitted,
  });

  /// The day whose rate converts an amount typed in dollars.
  final DateTime date;

  /// The amount to show; followed while the field is not focused, so a
  /// change made elsewhere (the other column emptied, a split's total shared
  /// out) appears here.
  final String initialValue;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  /// Called with the text when the field is left or submitted after its
  /// text was changed.
  final ValueChanged<String>? onCommitted;

  @override
  State<_AmountEditor> createState() => _AmountEditorState();
}

class _AmountEditorState extends State<_AmountEditor> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  // The text when the field gained focus, to tell whether it was changed.
  String _focusedText = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focusNode = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _AmountEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only a change of the amount itself counts: a split row's text is not
    // applied until the cell is left, so other rebuilds must keep it.
    if (widget.initialValue == oldWidget.initialValue) return;
    // Typing here changes the amount too, so only an amount different from
    // the typed one comes from elsewhere; it replaces the text even while
    // the field is focused (e.g. clicked just as a split total was shared).
    final wanted = _cents(widget.initialValue);
    if (wanted == null || wanted == _cents(_controller.text)) return;
    _controller.value = TextEditingValue(
      text: widget.initialValue,
      selection: TextSelection.collapsed(offset: widget.initialValue.length),
    );
    if (_focusNode.hasFocus) _focusedText = widget.initialValue;
  }

  static int? _cents(String text) {
    if (text.trim().isEmpty) return 0;
    final parsed = _parseAmountInput(text);
    return parsed == null ? null : toCents(parsed.abs());
  }

  void _commit() {
    final text = _controller.text;
    if (text == _focusedText) return;
    _focusedText = text;
    widget.onCommitted?.call(text);
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      _focusedText = _controller.text;
      return;
    }
    _commit();
    if (widget.onCommitted != null) {
      // The committed text may change the amount (netted against the other
      // column, or not at all): show the amount as it is once rebuilt.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _focusNode.hasFocus) return;
        _controller.text = widget.initialValue;
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final parsed = _parseAmountInput(_controller.text);
    if (parsed == null) return;
    final formatted = _formatAmountInput(parsed);
    _controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _dollarFields.remove(_controller);
    _controller.dispose();
    super.dispose();
  }

  void _onTyped(String value) {
    widget.onChanged(value);
    _convertDollars(context, _controller, widget.date, (euros) {
      widget.onChanged(euros);
      // Already left: apply it as leaving would have.
      if (!_focusNode.hasFocus) widget.onCommitted?.call(euros);
    });
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focusNode,
    textAlign: TextAlign.right,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    style: const TextStyle(fontSize: 13, color: Color(0xFF102A43)),
    onChanged: _onTyped,
    onSubmitted: (_) {
      _commit();
      widget.onSubmitted();
    },
    decoration: const InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
    ),
  );
}

class _TransactionImageCell extends StatelessWidget {
  const _TransactionImageCell({
    required this.bytes,
    required this.onDoubleTap,
    required this.onDelete,
  });
  final Uint8List? bytes;

  /// Picks a new image (add or replace); null when it is only to look at.
  final VoidCallback? onDoubleTap;
  final Future<bool> Function() onDelete;

  @override
  Widget build(BuildContext context) {
    final image = bytes == null
        ? const Icon(Icons.image_outlined, size: 17)
        : Image.memory(bytes!, width: 24, height: 24, fit: BoxFit.contain);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: bytes == null
            ? null
            : () => _showImageViewer(
                context,
                image: bytes!,
                onChange: onDoubleTap,
                onDelete: onDelete,
              ),
        onDoubleTap: onDoubleTap,
        child: Center(child: image),
      ),
    );
  }
}

/// Shows [image] with buttons to replace or delete it.
Future<void> _showImageViewer(
  BuildContext context, {
  required Uint8List image,
  required VoidCallback? onChange,
  required Future<bool> Function() onDelete,
}) async {
  final action = await showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Image.memory(image, fit: BoxFit.contain)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (onChange != null) ...[
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, 'delete'),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Διαγραφή'),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, 'change'),
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('Αλλαγή'),
                  ),
                ],
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Κλείσιμο'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  switch (action) {
    case 'change':
      onChange?.call();
    case 'delete':
      await onDelete();
  }
}

class _TransactionFlagIcon extends StatelessWidget {
  const _TransactionFlagIcon({required this.flag, required this.onPressed});
  final String flag;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    const colors = {
      'red': Color(0xFFF44336),
      'orange': Color(0xFFFF9800),
      'yellow': Color(0xFFFFC107),
      'green': Color(0xFF4CAF50),
      'blue': Color(0xFF42A5F5),
      'purple': Color(0xFFAB47BC),
    };
    final color = colors[flag.toLowerCase()];
    return IconButton(
      tooltip: color == null ? 'Flag' : '$flag flag - κλικ για αλλαγή',
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Icon(Icons.flag, size: 18, color: color ?? const Color(0xFFB0B7C3)),
    );
  }
}

class _TransactionStatusIcon extends StatelessWidget {
  const _TransactionStatusIcon({
    required this.status,
    required this.onPressed,
    this.enabled = true,
  });
  final String status;
  final VoidCallback onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final normalized = status.toLowerCase();
    final reconciled = normalized == 'reconciled';
    final cleared = normalized == 'cleared';
    return IconButton(
      tooltip: reconciled
          ? 'Reconciled'
          : cleared
          ? 'Cleared - κλικ για Uncleared'
          : 'Uncleared - κλικ για Cleared',
      onPressed: reconciled || !enabled ? null : onPressed,
      icon: Icon(
        reconciled
            ? Icons.lock
            : cleared
            ? Icons.check_circle
            : Icons.radio_button_unchecked,
        size: 18,
        color: reconciled
            ? const Color(0xFF5B8F29)
            : cleared
            ? const Color(0xFF2D8A5F)
            : const Color(0xFF9AA5B1),
      ),
    );
  }
}
