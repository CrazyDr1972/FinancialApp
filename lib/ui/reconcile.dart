part of '../main.dart';

/// Asks for the bank statement balance of [account] and shows how it
/// compares with the cleared balance. Returns the statement balance in cents,
/// or null when cancelled.
class _ReconcileDialog extends StatefulWidget {
  const _ReconcileDialog({
    required this.account,
    required this.clearedCents,
    required this.currency,
  });

  final String account;
  final int clearedCents;
  final NumberFormat currency;

  @override
  State<_ReconcileDialog> createState() => _ReconcileDialogState();
}

class _ReconcileDialogState extends State<_ReconcileDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: _formatAmountInput(fromCents(widget.clearedCents)),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int? get _statementCents {
    final parsed = _parseAmountInput(_controller.text);
    return parsed == null ? null : toCents(parsed);
  }

  void _submit() {
    final cents = _statementCents;
    if (cents != null) Navigator.pop(context, cents);
  }

  @override
  Widget build(BuildContext context) {
    final statement = _statementCents;
    final difference = statement == null ? null : statement - widget.clearedCents;
    return AlertDialog(
      title: Text('Συμφωνία λογαριασμού: ${widget.account}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Σημείωσε ως Cleared τις συναλλαγές που εμφανίζονται στο '
              'extrait της τράπεζας και γράψε το υπόλοιπό του.',
            ),
            const SizedBox(height: 14),
            Text(
              'Cleared υπόλοιπο: '
              '${widget.currency.format(fromCents(widget.clearedCents))}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Υπόλοιπο extrait',
              ),
            ),
            const SizedBox(height: 12),
            if (difference == null)
              const Text('Μη έγκυρο ποσό.')
            else if (difference == 0)
              const Text(
                'Τα υπόλοιπα συμφωνούν.',
                style: TextStyle(color: Color(0xFF159A9C)),
              )
            else
              Text(
                'Διαφορά: ${widget.currency.format(fromCents(difference))}. '
                'Θα προστεθεί συναλλαγή προσαρμογής.',
                style: const TextStyle(color: Color(0xFF9E3427)),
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
          onPressed: difference == null ? null : _submit,
          child: Text(
            difference == 0 || difference == null
                ? 'Συμφωνία'
                : 'Προσαρμογή και συμφωνία',
          ),
        ),
      ],
    );
  }
}
