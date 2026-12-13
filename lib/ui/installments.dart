part of '../main.dart';

typedef _InstallmentChoice = ({int totalCents, int count, DateTime date});

/// Asks how a purchase is paid in instalments.
class _InstallmentDialog extends StatefulWidget {
  const _InstallmentDialog({
    required this.totalCents,
    required this.count,
    required this.number,
    required this.date,
    required this.reconciled,
    required this.currency,
    required this.dateFormat,
  });

  final int totalCents;
  final int count;

  /// Which instalment the existing transaction becomes.
  final int number;
  final DateTime date;
  final bool reconciled;
  final NumberFormat currency;
  final DateFormat dateFormat;

  @override
  State<_InstallmentDialog> createState() => _InstallmentDialogState();
}

class _InstallmentDialogState extends State<_InstallmentDialog> {
  late final _total = TextEditingController(
    text: _formatAmountInput(fromCents(widget.totalCents)),
  );
  late final _count = TextEditingController(text: '${widget.count}');
  late DateTime _date = widget.date;

  @override
  void dispose() {
    _total.dispose();
    _count.dispose();
    super.dispose();
  }

  _InstallmentChoice? get _choice {
    final total = _parseAmountInput(_total.text);
    final count = int.tryParse(_count.text.trim());
    if (total == null || count == null) return null;
    if (count < 2 || count > 60 || count < widget.number) return null;
    final cents = toCents(total);
    if (cents < count) return null;
    return (totalCents: cents, count: count, date: _date);
  }

  /// `3 × 120,46 € + 3 × 120,45 €`.
  String _amounts(_InstallmentChoice choice) {
    final groups = <int, int>{};
    for (final cents in evenCents(choice.totalCents, choice.count)) {
      groups.update(cents, (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final entry in groups.entries)
        '${entry.value} × ${widget.currency.format(fromCents(entry.key))}',
    ].join(' + ');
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

  void _submit() {
    final choice = _choice;
    if (choice != null) Navigator.pop(context, choice);
  }

  @override
  Widget build(BuildContext context) {
    final choice = _choice;
    return AlertDialog(
      title: const Text('Μετατροπή σε δόσεις'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _total,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Σύνολο αγοράς',
                suffixText: '€',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _count,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Αριθμός δόσεων'),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: _pickDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Ημερομηνία ${widget.number}ης δόσης',
                  suffixIcon: const Icon(Icons.calendar_today_outlined),
                ),
                child: Text(widget.dateFormat.format(_date)),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              choice == null
                  ? 'Συμπληρώστε σύνολο και 2 έως 60 δόσεις.'
                  : '${_amounts(choice)}\n'
                        'Μία κάθε μήνα, έως '
                        '${widget.dateFormat.format(installmentDate(choice.date, choice.count - widget.number))}.',
            ),
            if (widget.reconciled)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Η συναλλαγή είναι Reconciled: η αλλαγή του ποσού θα '
                  'αλλάξει το συμφωνημένο υπόλοιπο.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
          onPressed: choice == null ? null : _submit,
          child: const Text('OK'),
        ),
      ],
    );
  }
}
