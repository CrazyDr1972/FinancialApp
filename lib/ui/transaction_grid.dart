part of '../main.dart';

String _displaySplitMemo(String memo) => withoutSplitPrefix(memo);

String _formatAmountInput(double value) =>
    NumberFormat('#,##0.00', 'el_GR').format(value);

double? _parseAmountInput(String value) {
  final normalized = value.trim().replaceAll(' ', '');
  if (normalized.isEmpty) return null;
  final european = normalized.contains(',')
      ? normalized.replaceAll('.', '').replaceAll(',', '.')
      : normalized;
  return double.tryParse(european);
}

class _TransactionTable extends StatelessWidget {
  const _TransactionTable({
    required this.transactions,
    required this.currency,
    required this.dateFormat,
    required this.onStatusChanged,
    required this.columnWidths,
    required this.onColumnWidthChanged,
    required this.sortColumnIndex,
    required this.sortAscending,
    required this.onSort,
    required this.selectedTransactions,
    required this.onTransactionSelected,
    required this.onSplitSelected,
    required this.onFlagPressed,
    required this.transactionImages,
    required this.onImageDoubleTap,
    required this.onImageDelete,
    required this.onContextMenu,
    required this.onEdit,
    required this.editingSplitKey,
    required this.editingSplitDraft,
    required this.editingTransaction,
    required this.onEditChanged,
    required this.onEditSave,
    required this.onEditCancel,
    required this.highlightEditing,
    required this.availableCategories,
    required this.onCreateCategory,
    required this.onEditSplitAmount,
    required this.onEditAddSplit,
    required this.collapsedSplits,
    required this.onSplitToggled,
    required this.scheduled,
    this.transferMerges = const {},
    this.repeatLabels = const {},
    this.listKey,
    this.revealId,
    this.showNewTransaction = false,
    this.onNewDatePressed,
    this.onNewCategoryPressed,
    this.availablePayees = const [],
    this.editVersion = 0,
    this.editingDirty = false,
    this.hiddenColumns = const {},
    this.balances,
    this.showAccount = false,
    this.readOnly = false,
  });

  /// Only to look at: no selection, editing, menu or changes of any kind.
  final bool readOnly;

  /// Adds the account column (the list of all the accounts).
  final bool showAccount;
  final List<Transaction> transactions;
  final NumberFormat currency;
  final DateFormat dateFormat;
  final ValueChanged<Transaction> onStatusChanged;
  final List<double> columnWidths;
  final void Function(int index, double width) onColumnWidthChanged;
  final int sortColumnIndex;
  final bool sortAscending;
  final void Function(int columnIndex, bool ascending) onSort;
  final Set<Transaction> selectedTransactions;
  final void Function(Transaction transaction, bool selected)
  onTransactionSelected;
  final void Function(List<Transaction> transactions, bool selected)
  onSplitSelected;
  final ValueChanged<Transaction> onFlagPressed;
  final Map<Transaction, Uint8List> transactionImages;
  final ValueChanged<Transaction> onImageDoubleTap;
  final Future<bool> Function(Transaction) onImageDelete;
  final void Function(Offset, Transaction, List<Transaction>?) onContextMenu;
  final void Function(Transaction, [String?]) onEdit;
  final String? editingSplitKey;
  final List<Transaction>? editingSplitDraft;
  final Transaction? editingTransaction;
  final ValueChanged<Transaction> onEditChanged;
  final VoidCallback onEditSave;
  final VoidCallback onEditCancel;
  final bool highlightEditing;
  final List<String> availableCategories;
  final _CreateCategory onCreateCategory;
  final List<String> availablePayees;
  final void Function(List<Transaction>, double) onEditSplitAmount;
  final VoidCallback onEditAddSplit;
  final Set<String> collapsedSplits;
  final void Function(String key, bool collapsed) onSplitToggled;
  final bool scheduled;

  /// Transfers shown as one row: the outflow row's id -> its inflow row,
  /// which is left out of the list (see `pairTransfers`).
  final Map<String, Transaction> transferMerges;

  /// Upcoming rows of scheduled transactions: row id -> how often it repeats.
  /// They cannot be selected or edited like real transactions.
  final Map<String, String> repeatLabels;

  /// Key of the row list and the row to scroll to (Go To Other Side).
  final GlobalKey? listKey;
  final String? revealId;
  final bool showNewTransaction;
  final VoidCallback? onNewDatePressed;
  final VoidCallback? onNewCategoryPressed;
  final int editVersion;

  /// The edited row has unsaved changes: show its Save/Cancel footer.
  final bool editingDirty;

  /// Columns left out (flags, images, memo).
  final Set<int> hiddenColumns;

  /// The running balance after each row, by id; null shows no such column.
  final Map<String, int>? balances;

  // Click state shared by the grid: the anchor row for Shift+click ranges and
  // the last plain click, used to detect double clicks without a gesture
  // recognizer (which would delay every single click).
  static String? _anchorKey;
  static String? _lastClickKey;
  static DateTime? _lastClickTime;

  List<_TransactionDisplayRow> _displayRows() {
    final rows = <_TransactionDisplayRow>[];
    final rowOrders = <int>[];
    final splitGroups = <String, List<Transaction>>{};
    final splitOrder = <String>[];
    final splitFirstOrder = <String, int>{};
    var order = 0;
    if (showNewTransaction &&
        editingTransaction != null &&
        editingSplitKey == '__new__' &&
        editingSplitDraft != null) {
      rows.add(
        _TransactionDisplayRow(
          editingTransaction!,
          children: editingSplitDraft,
          splitKey: '__new__',
        ),
      );
      rowOrders.add(-1);
    } else if (showNewTransaction &&
        editingTransaction != null &&
        editingSplitKey == null &&
        !transactions.contains(editingTransaction)) {
      rows.add(_TransactionDisplayRow(editingTransaction!));
      rowOrders.add(-1);
    }
    final hidden = {for (final other in transferMerges.values) other.id};
    for (final transaction in transactions.where(
      (item) => !hidden.contains(item.id),
    )) {
      final key = _splitKeyOf(transaction);
      if (key == null) {
        rows.add(
          _TransactionDisplayRow(
            transaction,
            mergedWith: transferMerges[transaction.id],
            repeatLabel: repeatLabels[transaction.id],
          ),
        );
        rowOrders.add(order);
        order++;
        continue;
      }
      if (!splitGroups.containsKey(key)) splitOrder.add(key);
      splitFirstOrder.putIfAbsent(key, () => order);
      splitGroups.putIfAbsent(key, () => []).add(transaction);
      order++;
    }
    for (final key in splitOrder) {
      final children = editingSplitKey == key && editingSplitDraft != null
          ? editingSplitDraft!
          : splitGroups[key]!;
      if (children.length < 2) {
        rows.add(
          _TransactionDisplayRow(
            children.first,
            mergedWith: transferMerges[children.first.id],
            repeatLabel: repeatLabels[children.first.id],
          ),
        );
        rowOrders.add(splitFirstOrder[key]!);
        continue;
      }
      final first = children.first;
      final parentMemo = children
          .map((child) => _displaySplitMemo(child.memo))
          .firstWhere((memo) => memo.isNotEmpty, orElse: () => '');
      // A collapsed split keeps the inflow of its merged transfer parts on
      // the master row, since their own rows are hidden.
      // An edited split opens, and closes again on Save or Cancel.
      final collapsedSplit =
          editingSplitKey != key && collapsedSplits.contains(key);
      final totalInflow = children.fold<int>(
        0,
        (sum, transaction) =>
            sum +
            transaction.inflowCents +
            (collapsedSplit
                ? transferMerges[transaction.id]?.inflowCents ?? 0
                : 0),
      );
      final totalOutflow = children.fold<int>(
        0,
        (sum, transaction) => sum + transaction.outflowCents,
      );
      final parent = Transaction(
        // Stable id so the synthesized parent row is the same across builds.
        id: 'split:$key',
        account: first.account,
        flag: first.flag,
        date: first.date,
        payee: first.payee,
        category: 'Split (Multiple Categories)...',
        categoryGroup: '',
        memo: parentMemo,
        outflowCents: totalOutflow,
        inflowCents: totalInflow,
        cleared: children.every((item) => item.cleared == 'Reconciled')
            ? 'Reconciled'
            : children.every((item) => item.cleared == 'Cleared')
            ? 'Cleared'
            : 'Uncleared',
      );
      final displayParent = editingSplitKey == key && editingTransaction != null
          ? editingTransaction!
          : parent;
      rows.add(
        _TransactionDisplayRow(
          displayParent,
          children: children,
          splitKey: key,
          collapsed: collapsedSplit,
          repeatLabel: repeatLabels[first.id],
        ),
      );
      rowOrders.add(splitFirstOrder[key]!);
    }
    final orderedIndexes = List.generate(rows.length, (index) => index)
      ..sort((first, second) => rowOrders[first].compareTo(rowOrders[second]));
    return orderedIndexes.map((index) => rows[index]).toList();
  }

  /// Every grid row in display order: parents, expanded split children and
  /// editor footers. Only the rows on screen are built into widgets.
  List<_GridEntry> _gridEntries() {
    final entries = <_GridEntry>[];
    final editingIsNew =
        showNewTransaction &&
        editingTransaction != null &&
        !transactions.contains(editingTransaction);
    for (final (stripe, displayRow) in _displayRows().indexed) {
      final isEditingRow = editingTransaction == displayRow.transaction;
      entries.add(
        _GridEntry(
          displayRow.toDataRow(
            columnWidths: columnWidths,
            dateFormat: dateFormat,
            currency: currency,
            onStatusChanged: onStatusChanged,
            onFlagPressed: onFlagPressed,
            transactionImages: transactionImages,
            onImageDoubleTap: onImageDoubleTap,
            onImageDelete: onImageDelete,
            onContextMenu: onContextMenu,
            editingTransaction: editingTransaction,
            editingSplitKey: editingSplitKey,
            highlightEditing: displayRow.isSplit && isEditingRow,
            onEditChanged: onEditChanged,
            onEditSave: onEditSave,
            onEditCancel: onEditCancel,
            availableCategories: availableCategories,
            onCreateCategory: onCreateCategory,
            availablePayees: availablePayees,
            onEditSplitAmount: onEditSplitAmount,
            isNewTransaction: editingIsNew && isEditingRow,
            onNewDatePressed: onNewDatePressed,
            onNewCategoryPressed: onNewCategoryPressed,
            selected: displayRow.isSplit
                ? displayRow.children!.every(selectedTransactions.contains)
                : selectedTransactions.contains(displayRow.transaction),
            onSelected: (selected) => displayRow.isSplit
                ? onSplitSelected(displayRow.children!, selected)
                : onTransactionSelected(displayRow.transaction, selected),
            enabled: !readOnly && displayRow.repeatLabel == null,
            readOnly: readOnly,
            onSplitToggled: displayRow.isSplit
                ? () => onSplitToggled(
                    displayRow.splitKey!,
                    !displayRow.collapsed,
                  )
                : null,
            editVersion: editVersion,
          ),
          source: displayRow,
          editTarget: displayRow,
          // A transfer shown as one row names both accounts as its payee.
          account: displayRow.mergedWith == null
              ? displayRow.transaction.account
              : '',
          stripe: stripe,
          // A split's parts have it after all of them, shown on its own row.
          balance:
              balances?[displayRow.isSplit
                  ? displayRow.children!.first.id
                  : displayRow.transaction.id],
        ),
      );
      if (!displayRow.isSplit || displayRow.collapsed) {
        if (isEditingRow) {
          entries.addAll(
            _newEditFooterRows(
              onSave: onEditSave,
              onCancel: onEditCancel,
              dirty: editingDirty,
              isNew: editingIsNew,
            ).map(
              (row) => _GridEntry(row, spans: const {6: 3}, stripe: stripe),
            ),
          );
        }
        continue;
      }
      for (final child in displayRow.children!) {
        final childRow = _TransactionDisplayRow(
          child,
          childOnly: true,
          splitKey: displayRow.splitKey,
          mergedWith: transferMerges[child.id],
          repeatLabel: repeatLabels[child.id],
        );
        entries.add(
          _GridEntry(
            childRow.toDataRow(
              columnWidths: columnWidths,
              currency: currency,
              dateFormat: dateFormat,
              onStatusChanged: onStatusChanged,
              onFlagPressed: onFlagPressed,
              transactionImages: transactionImages,
              onImageDoubleTap: onImageDoubleTap,
              onImageDelete: onImageDelete,
              onContextMenu: onContextMenu,
              editingTransaction: editingTransaction,
              editingSplitKey: editingSplitKey,
              highlightEditing: isEditingRow,
              onEditChanged: onEditChanged,
              onEditSave: onEditSave,
              onEditCancel: onEditCancel,
              availableCategories: availableCategories,
              onCreateCategory: onCreateCategory,
              availablePayees: availablePayees,
              onEditSplitAmount: onEditSplitAmount,
              isNewTransaction: false,
              onNewDatePressed: null,
              onNewCategoryPressed: null,
              selected: selectedTransactions.contains(child),
              onSelected: (selected) => onTransactionSelected(child, selected),
              enabled: !readOnly && childRow.repeatLabel == null,
              readOnly: readOnly,
              onSplitToggled: null,
              editVersion: editVersion,
            ),
            source: childRow,
            // Editing a split part edits the whole split from its parent row
            // (a scheduled one is edited part by part).
            editTarget: childRow.repeatLabel == null ? displayRow : childRow,
            stripe: stripe,
          ),
        );
      }
      if (editingSplitKey == displayRow.splitKey) {
        entries.addAll(
          _splitEditFooterRows(
            columnWidths: columnWidths,
            parent: displayRow.transaction,
            parts: displayRow.children!,
            onAddSplit: onEditAddSplit,
            onSave: onEditSave,
            onCancel: onEditCancel,
            dirty: editingDirty,
            isNew: editingIsNew,
          ).indexed.map(
            // The second footer row holds Save/Cancel, which need room.
            (item) => _GridEntry(
              item.$2,
              spans: item.$1 == 1 ? const {6: 3} : const {},
              stripe: stripe,
            ),
          ),
        );
      }
    }
    return entries;
  }

  /// A very light alternating background, kept well apart from the
  /// selection (lavender) and the future rows' beige.
  static Color? _stripeColor(int stripe, bool scheduled) {
    final odd = stripe.isOdd;
    if (scheduled) {
      return odd ? const Color(0xFFF7F2E6) : const Color(0xFFFBF8F0);
    }
    return odd ? const Color(0xFFF6F8FA) : null;
  }

  static String _rowKey(_TransactionDisplayRow row) =>
      '${row.transaction.id}|${row.childOnly}';

  /// Plain click: edits (double click, or switching while editing).
  /// Ctrl+click toggles selection; Shift+click selects from the anchor row.
  void _handleRowClick(List<_GridEntry> entries, int index) {
    final entry = entries[index];
    final source = entry.source;
    if (source == null || readOnly) return;
    final key = _rowKey(source);
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed) {
      final anchor = entries.indexWhere(
        (item) => item.source != null && _rowKey(item.source!) == _anchorKey,
      );
      if (anchor >= 0) {
        final from = math.min(anchor, index);
        final to = math.max(anchor, index);
        for (final item in entries.sublist(from, to + 1)) {
          if (!item.row.selected) item.row.onSelectChanged?.call(true);
        }
        return;
      }
    }
    if (keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      entry.row.onSelectChanged?.call(!entry.row.selected);
      _anchorKey = key;
      return;
    }
    final now = DateTime.now();
    final previous = _lastClickTime;
    final isDoubleClick =
        _lastClickKey == key &&
        previous != null &&
        now.difference(previous) <= const Duration(milliseconds: 500);
    _lastClickKey = isDoubleClick ? null : key;
    _lastClickTime = isDoubleClick ? null : now;
    if (isDoubleClick || editingTransaction != null) {
      final target = entry.editTarget ?? source;
      onEdit(target.transaction, target.splitKey);
    }
  }

  /// Scrolls the page so that row [index] of this list is in the middle.
  void _scheduleReveal(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = listKey?.currentContext;
      final renderObject = context?.findRenderObject();
      if (context == null || renderObject == null || !renderObject.attached) {
        return;
      }
      final position = Scrollable.maybeOf(context)?.position;
      if (position == null) return;
      final viewport = RenderAbstractViewport.maybeOf(renderObject);
      if (viewport == null) return;
      final start = viewport.getOffsetToReveal(renderObject, 0).offset;
      final target =
          start + index * _kGridRowHeight - position.viewportDimension / 2;
      position.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final entries = _gridEntries();
    final revealIndex = revealId == null
        ? -1
        : entries.indexWhere(
            (entry) => entry.source?.transaction.id == revealId,
          );
    if (revealIndex >= 0) _scheduleReveal(revealIndex);
    final selectable = entries.where(
      (entry) => entry.row.onSelectChanged != null,
    );
    final allSelected =
        selectable.isNotEmpty &&
        selectable.every((entry) => entry.row.selected);
    final anySelected = selectable.any((entry) => entry.row.selected);
    // With some or all selected ("-" or ticked) it clears them.
    void selectAll(bool? _) {
      final target = !anySelected;
      for (final entry in selectable) {
        if (entry.row.selected != target) entry.row.onSelectChanged!(target);
      }
    }

    return DecoratedSliver(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5EAF0)),
      ),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: _GridHeader(
              color: scheduled ? const Color(0xFFF3F0E7) : null,
              showSelectAll: !readOnly,
              selectAllValue: allSelected ? true : (anySelected ? null : false),
              onSelectAll: selectable.isEmpty ? null : selectAll,
              hidden: hiddenColumns,
              balanceHeader: balances == null ? null : _balanceHeader(),
              accountHeader: showAccount
                  ? _columnHeader(_kAccountColumn, 'Λογαριασμός')
                  : null,
              columns: [
                _iconColumnHeader(0, Icons.flag_outlined),
                _iconColumnHeader(1, Icons.image_outlined),
                _columnHeader(2, 'Ημερομηνία'),
                _columnHeader(3, 'Πληρωτής / Έμπορος'),
                _columnHeader(4, 'Κατηγορία'),
                _columnHeader(5, 'Memo'),
                _columnHeader(6, 'Outflow'),
                _columnHeader(7, 'Inflow'),
                _columnHeader(8, 'Κατάσταση'),
              ],
            ),
          ),
          SliverFixedExtentList.builder(
            key: listKey,
            itemExtent: _kGridRowHeight,
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final source = entry.source;
              return _GridRow(
                row: entry.row,
                spans: entry.spans,
                columnWidths: columnWidths,
                hidden: hiddenColumns,
                balance: balances == null ? null : _balanceCell(entry.balance),
                account: !showAccount
                    ? null
                    : source?.isPending ?? false
                    ? _pendingText(_CellText(entry.account))
                    : _CellText(entry.account),
                accountWidth: columnWidths[_kAccountColumn],
                defaultColor: _stripeColor(entry.stripe, scheduled),
                onClick: () => _handleRowClick(entries, index),
                onCheckboxChanged: (value) {
                  if (source != null) _anchorKey = _rowKey(source);
                  entry.row.onSelectChanged?.call(value);
                },
                onSecondaryTap: source == null || readOnly
                    ? null
                    : (position) => onContextMenu(
                        position,
                        source.transaction,
                        source.children,
                      ),
              );
            },
          ),
        ],
      ),
    );
  }

  List<DataRow> _splitEditFooterRows({
    required List<double> columnWidths,
    required Transaction parent,
    required List<Transaction> parts,
    required VoidCallback onAddSplit,
    required VoidCallback onSave,
    required VoidCallback onCancel,
    required bool dirty,
    required bool isNew,
  }) {
    final childrenNet = parts.fold<int>(0, (sum, part) => sum + part.netCents);
    final remainingCents = parent.netCents - childrenNet;
    final remainingOutflow = fromCents(
      remainingCents < 0 ? -remainingCents : 0,
    );
    final remainingInflow = fromCents(remainingCents > 0 ? remainingCents : 0);
    final amount = (double value) => Text(
      _formatAmountInput(value),
      style: TextStyle(
        fontSize: 13,
        color: const Color(0xFF102A43),
        fontWeight: value > 0 ? FontWeight.w700 : FontWeight.w400,
      ),
    );
    DataRow row({required List<DataCell> cells}) => DataRow(
      color: const MaterialStatePropertyAll(Color(0xFFDAD9FF)),
      cells: cells,
    );
    final emptyCells = List<DataCell>.generate(
      9,
      (_) => const DataCell(SizedBox.shrink()),
    );
    final amountsRow = [...emptyCells];
    amountsRow[3] = DataCell(
      TextButton.icon(
        onPressed: onAddSplit,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          alignment: Alignment.centerLeft,
        ),
        icon: const Icon(Icons.add_circle, size: 16),
        label: const Text('Add another split'),
      ),
    );
    // Next to the amounts, also when the memo column is left out.
    amountsRow[hiddenColumns.contains(5) ? 4 : 5] = const DataCell(
      Align(
        alignment: Alignment.centerRight,
        child: Text(
          'Amount remaining to assign:',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: Color(0xFF102A43)),
        ),
      ),
    );
    amountsRow[6] = DataCell(
      SizedBox(
        width: columnWidths[6],
        child: Padding(
          padding: const EdgeInsets.only(right: 15),
          child: Align(
            alignment: Alignment.centerRight,
            child: amount(remainingOutflow),
          ),
        ),
      ),
    );
    amountsRow[7] = DataCell(
      SizedBox(
        width: columnWidths[7],
        child: Padding(
          padding: const EdgeInsets.only(right: 15),
          child: Align(
            alignment: Alignment.centerRight,
            child: amount(remainingInflow),
          ),
        ),
      ),
    );

    final actionsRow = [...emptyCells];
    actionsRow[6] = DataCell(
      _EditActions(
        onSave: onSave,
        onCancel: onCancel,
        dirty: dirty,
        isNew: isNew,
      ),
    );
    return [row(cells: amountsRow), row(cells: actionsRow)];
  }

  List<DataRow> _newEditFooterRows({
    required VoidCallback onSave,
    required VoidCallback onCancel,
    required bool dirty,
    required bool isNew,
  }) {
    final emptyCells = List<DataCell>.generate(
      9,
      (_) => const DataCell(SizedBox.shrink()),
    );
    final cells = [...emptyCells];
    cells[6] = DataCell(
      _EditActions(
        onSave: onSave,
        onCancel: onCancel,
        dirty: dirty,
        isNew: isNew,
      ),
    );
    return [
      DataRow(
        color: const MaterialStatePropertyAll(Color(0xFFDAD9FF)),
        cells: cells,
      ),
    ];
  }

  Widget _columnHeader(int index, String label) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () =>
          onSort(index, sortColumnIndex == index ? !sortAscending : true),
      onHorizontalDragUpdate: (details) =>
          onColumnWidthChanged(index, columnWidths[index] + details.delta.dx),
      child: SizedBox(
        height: 34,
        width: columnWidths[index],
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (sortColumnIndex == index)
              Icon(
                sortAscending ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                size: 20,
                color: const Color(0xFF52606D),
              ),
            Container(width: 2, color: const Color(0xFFD8E0E8)),
          ],
        ),
      ),
    ),
  );

  Widget _balanceHeader() => const SizedBox(
    width: _kBalanceWidth,
    child: Text(
      'Υπόλοιπο',
      textAlign: TextAlign.right,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontWeight: FontWeight.w700),
    ),
  );

  Widget _balanceCell(int? cents) => cents == null
      ? const SizedBox.shrink()
      : Text(
          currency.format(fromCents(cents)),
          textAlign: TextAlign.right,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: Color(cents < 0 ? 0xFFD45D4C : 0xFF102A43),
          ),
        );

  Widget _iconColumnHeader(int index, IconData icon) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (details) =>
          onColumnWidthChanged(index, columnWidths[index] + details.delta.dx),
      child: SizedBox(
        height: 34,
        width: columnWidths[index],
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: 17, color: const Color(0xFF52606D)),
            Align(
              alignment: Alignment.centerRight,
              child: Container(width: 2, color: const Color(0xFFD8E0E8)),
            ),
          ],
        ),
      ),
    ),
  );
}

// Layout of the lazy transaction grid. Mirrors the old DataTable settings.
const double _kGridRowHeight = 34;
const double _kGridEdgeMargin = 8;
const double _kGridCheckboxWidth = 40;
const double _kGridColumnSpacing = 12;
const double _kBalanceWidth = 110;

/// The running balance goes before this column (Κατάσταση).
const int _kBalanceBefore = 8;

/// The account column has its own index but is shown before the date.
const int _kAccountColumn = 9;
const int _kAccountBefore = 2;

/// Total width of a grid row for the given column widths.
double _gridWidth(
  List<double> columnWidths, {
  Set<int> hidden = const {},
  bool balance = false,
  bool account = false,
}) {
  var width = _kGridEdgeMargin * 2 + _kGridCheckboxWidth;
  for (var index = 0; index < columnWidths.length; index++) {
    if (index == _kAccountColumn && !account) continue;
    if (!hidden.contains(index)) {
      width += columnWidths[index] + _kGridColumnSpacing;
    }
  }
  return balance ? width + _kBalanceWidth + _kGridColumnSpacing : width;
}

/// One grid row: its cells plus the transaction row it came from (null for
/// editor footers, which have no context menu or double-tap edit).
class _GridEntry {
  _GridEntry(
    this.row, {
    this.source,
    this.editTarget,
    this.spans = const {},
    this.stripe = 0,
    this.balance,
    this.account = '',
  });
  final DataRow row;

  /// Shown in the account column; a split's parts leave it empty.
  final String account;

  /// The account's balance after this row, in cents.
  final int? balance;

  /// Position of the transaction in the list (a split's parts, children and
  /// footers share it), for the alternating background.
  final int stripe;
  final _TransactionDisplayRow? source;

  /// The row to open for editing (a split part opens its whole split).
  final _TransactionDisplayRow? editTarget;

  /// Cells that extend over following (empty) columns: index -> column count.
  final Map<int, int> spans;
}

class _GridHeader extends StatelessWidget {
  const _GridHeader({
    required this.columns,
    required this.color,
    required this.selectAllValue,
    required this.onSelectAll,
    this.hidden = const {},
    this.balanceHeader,
    this.accountHeader,
    this.showSelectAll = true,
  });

  final bool showSelectAll;

  final Widget? accountHeader;

  final Set<int> hidden;
  final Widget? balanceHeader;
  final List<Widget> columns;
  final Color? color;
  final bool? selectAllValue;
  final ValueChanged<bool?>? onSelectAll;

  @override
  Widget build(BuildContext context) => Container(
    height: _kGridRowHeight,
    decoration: BoxDecoration(
      color: color,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      border: Border(bottom: Divider.createBorderSide(context)),
    ),
    child: DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.titleSmall,
      child: Row(
        children: [
          const SizedBox(width: _kGridEdgeMargin),
          SizedBox(
            width: _kGridCheckboxWidth,
            child: !showSelectAll
                ? null
                : Checkbox(
                    tristate: true,
                    value: selectAllValue,
                    onChanged: onSelectAll,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
          ),
          for (final (index, column) in columns.indexed) ...[
            if (index == _kAccountBefore && accountHeader != null) ...[
              const SizedBox(width: _kGridColumnSpacing),
              accountHeader!,
            ],
            if (index == _kBalanceBefore && balanceHeader != null) ...[
              const SizedBox(width: _kGridColumnSpacing),
              balanceHeader!,
            ],
            if (!hidden.contains(index)) ...[
              const SizedBox(width: _kGridColumnSpacing),
              column,
            ],
          ],
        ],
      ),
    ),
  );
}

/// Renders a [DataRow] as a fixed-height row with fixed column widths, so
/// rows can be built lazily instead of laying out the whole table.
class _GridRow extends StatelessWidget {
  const _GridRow({
    required this.row,
    required this.spans,
    required this.columnWidths,
    required this.defaultColor,
    required this.onClick,
    required this.onCheckboxChanged,
    required this.onSecondaryTap,
    this.hidden = const {},
    this.balance,
    this.account,
    this.accountWidth = 0,
  });

  /// The account cell, when that column is shown.
  final Widget? account;
  final double accountWidth;

  final Set<int> hidden;

  /// The running balance cell, when that column is shown.
  final Widget? balance;
  final DataRow row;
  final Map<int, int> spans;
  final List<double> columnWidths;
  final Color? defaultColor;
  final VoidCallback onClick;
  final ValueChanged<bool?> onCheckboxChanged;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final states = <WidgetState>{if (row.selected) WidgetState.selected};
    final cells = <Widget>[];
    for (var index = 0; index < row.cells.length;) {
      final span = spans[index] ?? 1;
      if (index == _kAccountBefore && account != null) {
        cells
          ..add(const SizedBox(width: _kGridColumnSpacing))
          ..add(SizedBox(width: accountWidth, child: account));
      }
      if (index == _kBalanceBefore && balance != null) {
        cells
          ..add(const SizedBox(width: _kGridColumnSpacing))
          ..add(SizedBox(width: _kBalanceWidth, child: balance));
      }
      if (hidden.contains(index)) {
        index += span;
        continue;
      }
      var width = 0.0;
      for (var column = index; column < index + span; column++) {
        width += columnWidths[column];
      }
      width += _kGridColumnSpacing * (span - 1);
      // Save/Cancel may extend over the balance column too.
      if (balance != null &&
          index < _kBalanceBefore &&
          index + span > _kBalanceBefore) {
        width += _kBalanceWidth + _kGridColumnSpacing;
      }
      cells
        ..add(const SizedBox(width: _kGridColumnSpacing))
        ..add(
          SizedBox(
            width: width,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: row.cells[index].child,
            ),
          ),
        );
      index += span;
    }
    // Spanned columns still take their space so later columns line up.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClick,
      onSecondaryTapDown: onSecondaryTap == null
          ? null
          : (details) => onSecondaryTap!(details.globalPosition),
      child: Container(
        decoration: BoxDecoration(
          color: row.color?.resolve(states) ?? defaultColor,
          border: Border(bottom: Divider.createBorderSide(context)),
        ),
        child: Row(
          children: [
            const SizedBox(width: _kGridEdgeMargin),
            SizedBox(
              width: _kGridCheckboxWidth,
              child: row.onSelectChanged == null
                  ? null
                  : Checkbox(
                      value: row.selected,
                      onChanged: onCheckboxChanged,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
            ),
            ...cells,
          ],
        ),
      ),
    );
  }
}

/// How many transactions [list] shows: a split counts once, whatever its
/// parts, and so does a transfer whose other side is hidden by [merges].
int _countTransactions(
  Iterable<Transaction> list, [
  Map<String, Transaction> merges = const {},
]) {
  final hidden = {for (final other in merges.values) other.id};
  return {
    for (final item in list)
      if (!hidden.contains(item.id)) splitGroupKey(item) ?? item.id,
  }.length;
}

/// Whether an amount of a split is typed but not yet applied: that happens
/// when the cell is left, or on Save.
final _splitAmountTyped = ValueNotifier(false);

/// Cancel and Save under the row being edited, inactive while nothing has
/// changed (Esc still closes it). A new row can always be cancelled.
class _EditActions extends StatelessWidget {
  const _EditActions({
    required this.onSave,
    required this.onCancel,
    required this.dirty,
    required this.isNew,
  });
  final VoidCallback onSave;
  final VoidCallback onCancel;
  final bool dirty;
  final bool isNew;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: ValueListenableBuilder<bool>(
      valueListenable: _splitAmountTyped,
      builder: (context, typed, _) {
        final changed = dirty || typed;
        // Scaled down when the columns are squeezed.
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton(
                onPressed: changed || isNew ? onCancel : null,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              // An unbalanced split is refused with a message on saving.
              FilledButton(
                onPressed: changed ? onSave : null,
                child: const Text('Save'),
              ),
            ],
          ),
        );
      },
    ),
  );
}
