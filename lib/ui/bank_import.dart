part of '../main.dart';

/// What the user chose in the bank import preview.
class _BankImportChoice {
  const _BankImportChoice({
    required this.account,
    required this.rows,
    required this.stamped,
    required this.count,
    required this.aliases,
  });

  /// Payees to remember for merchants, by [bankMerchantKey].
  final Map<String, String> aliases;

  final String account;

  /// How many bank lines are added.
  final int count;

  /// The rows to add.
  final List<Transaction> rows;

  /// Existing rows that get the bank's reference number.
  final List<Transaction> stamped;
}

/// Shows what importing a bank file would do (new lines with a checkbox, the
/// lines already in the register counted) and returns the choice.
class _BankImportDialog extends StatefulWidget {
  const _BankImportDialog({
    required this.statement,
    required this.accounts,
    required this.initialAccount,
    required this.existing,
    required this.currency,
    required this.dateFormat,
    required this.payees,
    required this.categories,
    required this.aliases,
  });

  /// Payees chosen in earlier imports, by [bankMerchantKey].
  final Map<String, String> aliases;

  final List<String> payees;

  /// `Group: Name` labels.
  final List<String> categories;

  final BankStatement statement;
  final List<String> accounts;
  final String initialAccount;
  final List<Transaction> existing;
  final NumberFormat currency;
  final DateFormat dateFormat;

  @override
  State<_BankImportDialog> createState() => _BankImportDialogState();
}

class _BankImportDialogState extends State<_BankImportDialog> {
  late String _account = widget.initialAccount;
  late BankImportPlan _plan = _planFor(_account);
  final _unchecked = <String>{};

  /// Lines the user changed, by bank reference.
  final _edited = <String, _BankDraft>{};

  /// Payees the user chose now, by [bankMerchantKey].
  final _chosenPayees = <String, String>{};

  /// The parts the user last gave a line of a marketplace, by payee and
  /// plain or split. Its other lines of the same kind that were not edited
  /// take the categories; no line changes between plain and split.
  final _templates = <(String, bool), List<BankPart>>{};

  BankImportPlan _planFor(String account) => planBankImport(
    statement: widget.statement,
    account: account,
    existing: widget.existing,
    aliases: widget.aliases,
  );

  List<PlannedBankLine> get _chosen => [
    for (final line in _plan.fresh)
      if (!_unchecked.contains(line.line.reference)) line,
  ];

  _BankDraft _draftOf(PlannedBankLine item) {
    final edited = _edited[item.line.reference];
    if (edited != null) return edited;
    final chosen = _chosenPayees[bankMerchantKey(item.line.description)];
    final payee = chosen ?? item.rows.first.payee;
    final parts = chosen == null
        ? item.parts
        : _plan.suggest(item.line, chosen);
    final template = _templates[(payee, parts.length > 1)];
    return _BankDraft(
      payee,
      template == null ? parts : reshapeBankParts(item.line, template),
    );
  }

  /// Keeps what the user made of a line.
  void _keep(PlannedBankLine item, _BankDraft draft) {
    _edited[item.line.reference] = draft;
    if (isMarketplace(draft.payee)) {
      _templates[(draft.payee, draft.isSplit)] = draft.parts;
    }
  }

  /// Remembers [payee] for the merchant of [item] and applies it to the
  /// merchant's other new lines.
  void _rememberPayee(PlannedBankLine item, String payee) {
    final key = bankMerchantKey(item.line.description);
    _chosenPayees[key] = payee;
    for (final other in _plan.fresh) {
      // Lines already under this payee keep what the user made of them.
      if (bankMerchantKey(other.line.description) == key &&
          _edited[other.line.reference]?.payee != payee) {
        _edited.remove(other.line.reference);
      }
    }
  }

  Future<void> _pickPayee(PlannedBankLine item, _BankDraft draft) async {
    final payee = await showDialog<String>(
      context: context,
      builder: (context) =>
          _PayeePickerDialog(payees: _payeeChoices, current: draft.payee),
    );
    if (payee == null || !mounted) return;
    setState(() {
      _rememberPayee(item, payee);
      _unchecked.remove(item.line.reference);
    });
  }

  List<String> get _payeeChoices => {
    ...widget.payees,
    for (final account in widget.accounts)
      if (account != _account) 'Transfer : $account',
  }.toList();

  Future<void> _edit(PlannedBankLine item, _BankDraft draft) async {
    final result = await showDialog<_BankDraft>(
      context: context,
      builder: (context) => _BankLineDialog(
        line: item.line,
        initial: draft,
        suggest: _plan.suggest,
        payees: _payeeChoices,
        categories: widget.categories,
        currency: widget.currency,
        dateFormat: widget.dateFormat,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.payee != draft.payee) _rememberPayee(item, result.payee);
      _keep(item, result);
      _unchecked.remove(item.line.reference);
    });
  }

  void _setSplit(PlannedBankLine item, bool split) {
    final draft = _draftOf(item);
    if (split == draft.isSplit) return;
    if (!split) {
      final first = draft.parts.first;
      setState(
        () => _keep(
          item,
          _BankDraft(draft.payee, [
            BankPart(
              payee: draft.payee,
              category: first.category,
              categoryGroup: first.categoryGroup,
              memo: first.memo,
              cents: item.line.cents,
            ),
          ]),
        ),
      );
      return;
    }
    final suggested = _plan.suggest(item.line, draft.payee);
    if (suggested.length > 1) {
      setState(() => _keep(item, _BankDraft(draft.payee, suggested)));
      return;
    }
    // Nothing to copy: the user fills in a second part.
    final parts = [...draft.parts, BankPart(payee: draft.payee, cents: 0)];
    _edit(
      item,
      _BankDraft(
        draft.payee,
        isMarketplace(draft.payee) ? reshapeBankParts(item.line, parts) : parts,
      ),
    );
  }

  void _submit() {
    final chosen = _chosen;
    final accounts = widget.accounts.toSet();
    Navigator.pop(
      context,
      _BankImportChoice(
        account: _account,
        count: chosen.length,
        rows: [
          for (final item in chosen)
            if (item.line.isPayment)
              ...item.rows
            else
              ...buildBankRows(
                line: item.line,
                account: _account,
                parts: _draftOf(item).parts,
                accounts: accounts,
              ),
        ],
        stamped: _plan.stamped,
        aliases: {..._plan.referencePayees, ..._chosenPayees},
      ),
    );
  }

  String _partLabel(BankPart part) => part.categoryGroup.isEmpty
      ? part.category
      : '${part.categoryGroup}: ${part.category}';

  Widget _buildLine(PlannedBankLine item) {
    final draft = item.line.isPayment ? null : _draftOf(item);
    final details = draft == null
        ? item.rows.first.memo
        : [
            for (final part in draft.parts)
              [
                if (transferTargetOf(part.payee) != null &&
                    part.payee != draft.payee)
                  part.payee,
                if (_partLabel(part).isNotEmpty) _partLabel(part),
                if (bankMemo(item.line, draft.parts, part).isNotEmpty)
                  bankMemo(item.line, draft.parts, part),
                if (draft.isSplit)
                  widget.currency.format(fromCents(part.cents)),
              ].join(' · '),
          ].join('\n');
    return ListTile(
      dense: true,
      leading: Checkbox(
        value: !_unchecked.contains(item.line.reference),
        onChanged: (value) => setState(() {
          if (value == true) {
            _unchecked.remove(item.line.reference);
          } else {
            _unchecked.add(item.line.reference);
          }
        }),
      ),
      title: Row(
        children: [
          Text('${widget.dateFormat.format(item.line.date)}  '),
          Flexible(
            child: draft == null
                ? Text(item.rows.first.payee, overflow: TextOverflow.ellipsis)
                : Tooltip(
                    message: 'Τράπεζα: ${bankPayeeName(item.line.description)}',
                    child: InkWell(
                      onTap: () => _pickPayee(item, draft),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              draft.payee,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const Icon(Icons.arrow_drop_down, size: 18),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
      subtitle: details.isEmpty ? null : Text(details),
      onTap: draft == null ? null : () => _edit(item, draft),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.currency.format(fromCents(-item.line.cents))),
          const SizedBox(width: 12),
          SizedBox(
            // Payments have no controls; this keeps the amounts in a column.
            width: 250,
            child: draft == null
                ? null
                : Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(value: false, label: Text('Απλή')),
                          ButtonSegment(value: true, label: Text('Split')),
                        ],
                        selected: {draft.isSplit},
                        onSelectionChanged: (value) =>
                            _setSplit(item, value.single),
                      ),
                      IconButton(
                        tooltip: 'Επεξεργασία',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => _edit(item, draft),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fresh = _plan.fresh.toList();
    final known = _plan.known.length;
    final card = widget.statement.cardLast4;
    return AlertDialog(
      title: const Text('Εισαγωγή από τράπεζα'),
      content: SizedBox(
        width: 820,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Λογαριασμός: '),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: _account,
                  items: [
                    for (final account in widget.accounts)
                      DropdownMenuItem(value: account, child: Text(account)),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      _account = value;
                      _plan = _planFor(value);
                      _unchecked.clear();
                      _edited.clear();
                      _chosenPayees.clear();
                      _templates.clear();
                    });
                  },
                ),
                if (card != null) Text('   (κάρτα …$card)'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${fresh.length} νέες γραμμές · $known υπάρχουν ήδη στον '
              'λογαριασμό και δεν θα προστεθούν.',
            ),
            const SizedBox(height: 8),
            Expanded(
              child: fresh.isEmpty
                  ? const Center(child: Text('Δεν υπάρχει τίποτα νέο.'))
                  : ListView(
                      children: [for (final item in fresh) _buildLine(item)],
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
        FilledButton(
          onPressed: _chosen.isEmpty && _plan.stamped.isEmpty ? null : _submit,
          child: Text('Εισαγωγή (${_chosen.length})'),
        ),
      ],
    );
  }
}
