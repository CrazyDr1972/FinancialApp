part of '../main.dart';

/// What the user chose in the bank import preview.
class _BankImportChoice {
  const _BankImportChoice({
    required this.account,
    required this.rows,
    required this.stamped,
  });

  final String account;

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
  });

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

  BankImportPlan _planFor(String account) => planBankImport(
    statement: widget.statement,
    account: account,
    existing: widget.existing,
  );

  List<PlannedBankLine> get _chosen => [
    for (final line in _plan.fresh)
      if (!_unchecked.contains(line.line.reference)) line,
  ];

  void _submit() => Navigator.pop(
    context,
    _BankImportChoice(
      account: _account,
      rows: [for (final line in _chosen) ...line.rows],
      stamped: _plan.stamped,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final fresh = _plan.fresh.toList();
    final known = _plan.known.length;
    final card = widget.statement.cardLast4;
    return AlertDialog(
      title: const Text('Εισαγωγή από τράπεζα'),
      content: SizedBox(
        width: 640,
        height: 480,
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
                      children: [
                        for (final item in fresh)
                          CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: !_unchecked.contains(item.line.reference),
                            onChanged: (value) => setState(() {
                              if (value == true) {
                                _unchecked.remove(item.line.reference);
                              } else {
                                _unchecked.add(item.line.reference);
                              }
                            }),
                            title: Text(
                              '${widget.dateFormat.format(item.line.date)}  '
                              '${item.rows.first.payee}',
                            ),
                            subtitle: Text(
                              [
                                if (item.rows.first.category.isNotEmpty &&
                                    item.rows.first.transferLinkId == null)
                                  item.rows.first.categoryGroup.isEmpty
                                      ? item.rows.first.category
                                      : '${item.rows.first.categoryGroup}: '
                                            '${item.rows.first.category}',
                                if (item.rows.first.memo.isNotEmpty)
                                  item.rows.first.memo,
                              ].join(' · '),
                            ),
                            secondary: Text(
                              widget.currency.format(
                                fromCents(-item.line.cents),
                              ),
                            ),
                          ),
                      ],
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
