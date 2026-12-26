part of '../main.dart';

/// What the user chose in the bank import preview.
class _BankImportChoice {
  const _BankImportChoice({
    required this.account,
    required this.rows,
    required this.stamped,
    required this.count,
    required this.aliases,
    this.removed = const [],
  });

  /// Rows to delete.
  final List<Transaction> removed;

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
    required this.onCreateCategory,
    required this.aliases,
    this.planner,
  });

  /// Matches the file with an account; the Piraeus card's way when null.
  final BankImportPlan Function(String account)? planner;

  /// Payees chosen in earlier imports, by [bankMerchantKey].
  final Map<String, String> aliases;

  final List<String> payees;

  /// `Group: Name` labels, as they are now.
  final List<String> Function() categories;
  final _CreateCategory onCreateCategory;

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

  /// Lines not to be added: at first those whose purchase is already entered
  /// with its whole amount.
  late final _unchecked = _alreadyWhole();

  /// Totals of purchases in instalments typed by the user, by series.
  final _totals = <String, int>{};

  /// Lines whose later instalments are not to be made.
  final _noFollowing = <String>{};

  /// Differences not to be corrected, and entries the bank does not have
  /// that are to be deleted.
  final _skippedFixes = <String>{};
  final _deleted = <String>{};
  bool _adjust = true;

  Set<String> _alreadyWhole() => {
    for (final item in _plan.fresh)
      if (item.fullCharge != null || item.optional) item.line.reference,
  };

  int? _totalOf(PlannedBankLine item) => _totals[item.line.series];

  List<int> _followingOf(PlannedBankLine item) =>
      _noFollowing.contains(item.line.reference) ? const [] : item.following;

  /// Lines the user changed, by bank reference.
  final _edited = <String, _BankDraft>{};

  /// Payees the user chose now, by [bankMerchantKey].
  final _chosenPayees = <String, String>{};

  /// The categorised parts the user last gave a line, by payee and plain or
  /// split, and by payee alone. They are suggested wherever the payee is
  /// chosen again; a marketplace's other lines of the same kind also follow.
  /// No line changes between plain and split by itself.
  final _templates = <(String, bool), List<BankPart>>{};
  final _lastSet = <String, List<BankPart>>{};

  /// Plain or split, for the merchants whose payee the user chose.
  final _chosenSplit = <String, bool>{};

  BankImportPlan _planFor(String account) =>
      widget.planner?.call(account) ??
      planBankImport(
        statement: widget.statement,
        account: account,
        existing: widget.existing,
        aliases: widget.aliases,
      );

  List<PlannedBankLine> get _chosen => [
    for (final line in _plan.fresh)
      if (!_unchecked.contains(line.line.reference)) line,
  ];

  /// The parts suggested for [line] paid to [payee], as a plain or split one
  /// when [split] says so (there may be nothing to make a split of).
  List<BankPart> _suggest(BankLine line, String payee, {bool? split}) =>
      _withoutHidden(_suggestFromHistory(line, payee, split: split));

  /// A hidden category is not suggested again.
  List<BankPart> _withoutHidden(List<BankPart> parts) => [
    for (final part in parts)
      if (part.categoryGroup == _hiddenCategoryGroup)
        BankPart(payee: part.payee, cents: part.cents, memo: part.memo)
      else
        part,
  ];

  List<BankPart> _suggestFromHistory(
    BankLine line,
    String payee, {
    bool? split,
  }) {
    final set = split == null ? _lastSet[payee] : _templates[(payee, split)];
    if (set != null) return reshapeBankParts(line, set);
    var parts = _plan.suggest(line, payee);
    if (split == false && parts.length > 1) {
      parts = reshapeBankParts(line, [parts.first]);
    }
    // Nothing in the register: the category of the other kind.
    final other = _lastSet[payee];
    if (parts.length == 1 && parts.single.category.isEmpty && other != null) {
      parts = reshapeBankParts(line, [other.first]);
    }
    return parts;
  }

  _BankDraft _draftOf(PlannedBankLine item) {
    final edited = _edited[item.line.reference];
    if (edited != null) return edited;
    final draft = _draftFromHistory(item);
    return _BankDraft(draft.payee, _withoutHidden(draft.parts));
  }

  _BankDraft _draftFromHistory(PlannedBankLine item) {
    final key = bankMerchantKey(item.line.description);
    final chosen = _chosenPayees[key];
    final payee = chosen ?? item.rows.first.payee;
    final split = chosen == null ? item.parts.length > 1 : _chosenSplit[key]!;
    if (chosen != null) {
      return _BankDraft(payee, _suggest(item.line, payee, split: split));
    }
    final template = isMarketplace(payee) ? _templates[(payee, split)] : null;
    if (template != null) {
      return _BankDraft(payee, reshapeBankParts(item.line, template));
    }
    // A plain line with no category takes the one set on a split.
    final other = isMarketplace(payee) ? _lastSet[payee] : null;
    if (!split && item.parts.single.category.isEmpty && other != null) {
      return _BankDraft(payee, reshapeBankParts(item.line, [other.first]));
    }
    return _BankDraft(payee, item.parts);
  }

  /// Keeps what the user made of a line.
  void _keep(PlannedBankLine item, _BankDraft draft) {
    _edited[item.line.reference] = draft;
    if (draft.parts.any((part) => part.category.isNotEmpty)) {
      _templates[(draft.payee, draft.isSplit)] = draft.parts;
      _lastSet[draft.payee] = draft.parts;
    }
  }

  /// Remembers [payee] for the merchant of [item] and applies it to the
  /// merchant's other new lines.
  void _rememberPayee(PlannedBankLine item, String payee) {
    final key = bankMerchantKey(item.line.description);
    _chosenPayees[key] = payee;
    _chosenSplit[key] = _suggest(item.line, payee).length > 1;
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
        suggest: _suggest,
        payees: _payeeChoices,
        categories: widget.categories,
        onCreateCategory: widget.onCreateCategory,
        currency: widget.currency,
        dateFormat: widget.dateFormat,
        totalCents: _totalOf(item) ?? item.line.estimatedTotalCents,
        following: item.following,
        createFollowing: !_noFollowing.contains(item.line.reference),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      final series = item.line.series;
      if (series != null) {
        final total = result.totalCents;
        if (total != null && total != item.line.estimatedTotalCents) {
          _totals[series] = total;
        } else {
          _totals.remove(series);
        }
        if (result.createFollowing) {
          _noFollowing.remove(item.line.reference);
        } else {
          _noFollowing.add(item.line.reference);
        }
      }
      if (result.payee != draft.payee) _rememberPayee(item, result.payee);
      _keep(item, result);
      _unchecked.remove(item.line.reference);
    });
  }

  void _setSplit(PlannedBankLine item, bool split) {
    final draft = _draftOf(item);
    if (split == draft.isSplit) return;
    if (!split) {
      var first = draft.parts.first;
      final set = _templates[(draft.payee, false)];
      if (first.category.isEmpty && set != null) first = set.single;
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
    final suggested = _suggest(item.line, draft.payee, split: true);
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

  void _submit() => Navigator.pop(context, _choice());

  /// What would be imported, with the balance adjustment of an account's
  /// statement.
  _BankImportChoice _choice() {
    final chosen = _chosen;
    final accounts = widget.accounts.toSet();
    // Rows added from a statement are locked, like those it confirms.
    Transaction settled(Transaction t) => _plan.settles && t.account == _account
        ? t.copyWith(cleared: 'Reconciled')
        : t;
    final check = _plan.check;
    var removed = [for (final item in chosen) ...item.replaces];
    var rows = [
      for (final row in [
        for (final item in chosen) ...item.extra,
        for (final item in chosen)
          // Cashback and fees are made as they are by the planner.
          if ((item.line.isPayment && check == null) ||
              (item.line.reference.startsWith('viva-') &&
                  !_edited.containsKey(item.line.reference)))
            ...item.rows
          else
            ...buildBankRows(
              line: item.line,
              account: _account,
              parts: _draftOf(item).parts,
              accounts: accounts,
              totalCents: _totalOf(item),
              following: _followingOf(item),
            ),
      ])
        settled(row),
    ];
    var stamped = _plan.stamped;
    if (check != null) {
      stamped = [
        ...stamped,
        for (final fix in check.fixes)
          if (!_skippedFixes.contains(fix.id)) ...fix.rows,
      ];
      removed = [
        for (final entry in check.absent)
          if (_deleted.contains(entry.id)) ...entry.rows,
      ];
      if (_adjust) {
        final adjustment = check.adjust(
          _after(rows, stamped, removed),
          today: DateTime.now(),
        );
        rows = [...rows, ...adjustment.add];
        stamped = [...stamped, ...adjustment.change];
        removed = [...removed, ...adjustment.remove];
      }
    }
    return _BankImportChoice(
      account: _account,
      count: chosen.length,
      removed: removed,
      rows: rows,
      stamped: stamped,
      aliases: {..._plan.referencePayees, ..._chosenPayees},
    );
  }

  /// The register with these changes made.
  List<Transaction> _after(
    List<Transaction> rows,
    List<Transaction> stamped,
    List<Transaction> removed,
  ) {
    final changed = {for (final t in stamped) t.id: t};
    final gone = {for (final t in removed) t.id};
    return [
      for (final t in widget.existing)
        if (!gone.contains(t.id)) changed[t.id] ?? t,
      ...rows,
    ];
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800)),
  );

  Widget _option(String text, bool value, ValueChanged<bool> onChanged) =>
      CheckboxListTile(
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        value: value,
        onChanged: (value) => setState(() => onChanged(value!)),
        title: Text(text),
      );

  /// The bank's balance, the app's after the import, and the adjustment.
  Widget _balance(AccountCheck check) {
    String money(int cents) => widget.currency.format(fromCents(cents));
    // As it would be without touching the adjustment.
    final adjust = _adjust;
    _adjust = false;
    final choice = _choice();
    _adjust = adjust;
    final result = check.adjust(
      _after(choice.rows, choice.stamped, choice.removed),
      today: DateTime.now(),
    );
    final difference = result.after - result.before;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Υπόλοιπο τράπεζας ${money(check.bankCents)} · app μετά την '
          'εισαγωγή ${money(check.bankCents - difference)}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (difference != 0)
          _option(
            'Διόρθωση συμφωνίας: ${money(result.before)} → '
            '${money(result.after)}, ώστε να συμφωνεί με την τράπεζα',
            _adjust,
            (value) => _adjust = value,
          ),
      ],
    );
  }

  String _partLabel(BankPart part) => part.categoryGroup.isEmpty
      ? part.category
      : '${part.categoryGroup}: ${part.category}';

  Widget _buildLine(PlannedBankLine item) {
    final draft = item.line.isPayment && _plan.check == null
        ? null
        : _draftOf(item);
    String memoOf(BankPart part) =>
        bankMemo(item.line, draft!.parts, part, totalCents: _totalOf(item));
    final following = _followingOf(item);
    final full = item.fullCharge;
    final notes = [
      ?item.note,
      if (following.isNotEmpty)
        '+ ${following.length} επόμενες δόσεις (${following.first}–'
            '${following.last}), σύνολο αγοράς ${widget.currency.format(fromCents(_totalOf(item) ?? item.line.estimatedTotalCents))}'
            '${_totalOf(item) == null ? ' (εκτίμηση)' : ''}',
      if (full != null)
        'Η αγορά υπάρχει ήδη ολόκληρη στις '
            '${widget.dateFormat.format(full.date)}: κάντε της δεξί κλικ → '
            '«Μετατροπή σε δόσεις».',
    ];
    final details = draft == null
        ? item.rows.first.memo
        : [
            for (final part in draft.parts)
              [
                if (transferTargetOf(part.payee) != null &&
                    part.payee != draft.payee)
                  part.payee,
                if (_partLabel(part).isNotEmpty) _partLabel(part),
                if (memoOf(part).isNotEmpty) memoOf(part),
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
      subtitle: details.isEmpty && notes.isEmpty
          ? null
          : Text([if (details.isNotEmpty) details, ...notes].join('\n')),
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
    final check = _plan.check;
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
                      _skippedFixes.clear();
                      _deleted.clear();
                      _account = value;
                      _plan = _planFor(value);
                      _unchecked
                        ..clear()
                        ..addAll(_alreadyWhole());
                      _totals.clear();
                      _noFollowing.clear();
                      _edited.clear();
                      _chosenPayees.clear();
                      _templates.clear();
                      _lastSet.clear();
                      _chosenSplit.clear();
                    });
                  },
                ),
                if (card != null) Text('   (κάρτα …$card)'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${fresh.length} νέες γραμμές · $known υπάρχουν ήδη στον '
              'λογαριασμό και δεν θα προστεθούν.'
              '${_plan.installmentUpdates.isEmpty ? '' : ' Οι δόσεις τους που είχαν δημιουργηθεί θα πάρουν το ποσό και την ημερομηνία της τράπεζας.'}',
            ),
            if (_plan.notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Θα διορθωθούν: ${_plan.notes.join(' · ')}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
            if (_plan.settles) ...[
              const SizedBox(height: 6),
              const Text(
                'Όσες συμφωνούν με το αρχείο, και όσες προστεθούν, '
                'κλειδώνονται (reconciled).',
              ),
            ],
            if (_plan.unmatched.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'Στο app αλλά όχι στο αρχείο (μένουν όπως είναι): '
                '${_plan.unmatched.join(' · ')}',
                style: const TextStyle(
                  color: _kPendingColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Expanded(
              child: check == null && fresh.isEmpty
                  ? const Center(child: Text('Δεν υπάρχει τίποτα νέο.'))
                  : ListView(
                      children: [
                        if (check != null && check.fixes.isNotEmpty) ...[
                          _heading('Διορθώσεις'),
                          for (final fix in check.fixes)
                            _option(
                              fix.text,
                              !_skippedFixes.contains(fix.id),
                              (value) => value
                                  ? _skippedFixes.remove(fix.id)
                                  : _skippedFixes.add(fix.id),
                            ),
                        ],
                        if (check != null && fresh.isNotEmpty)
                          _heading('Λείπουν από το app'),
                        for (final item in fresh) _buildLine(item),
                        if (check != null && check.absent.isNotEmpty) ...[
                          _heading(
                            'Στο app αλλά όχι στην τράπεζα '
                            '(τσεκάρετε όσες θέλετε να σβηστούν)',
                          ),
                          for (final entry in check.absent)
                            _option(
                              entry.text,
                              _deleted.contains(entry.id),
                              (value) => value
                                  ? _deleted.add(entry.id)
                                  : _deleted.remove(entry.id),
                            ),
                        ],
                      ],
                    ),
            ),
            if (check != null) ...[const SizedBox(height: 8), _balance(check)],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: check == null && _chosen.isEmpty && _plan.stamped.isEmpty
              ? null
              : _submit,
          child: Text('Εισαγωγή (${_chosen.length})'),
        ),
      ],
    );
  }
}
