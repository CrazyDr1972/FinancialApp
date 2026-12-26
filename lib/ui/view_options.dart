part of '../main.dart';

const _presetLabels = {
  DatePreset.thisMonth: 'Αυτός ο μήνας',
  DatePreset.lastMonth: 'Προηγούμενος μήνας',
  DatePreset.latest3Months: 'Τελευταίοι 3 μήνες',
  DatePreset.thisYear: 'Φέτος',
  DatePreset.lastYear: 'Πέρσι',
  DatePreset.all: 'Όλες οι ημερομηνίες',
};

/// The View button's text: says what is left out, so a period chosen earlier
/// is not mistaken for missing rows.
String _viewButtonLabel(ViewOptions view) {
  String month(DateTime? value) =>
      value == null ? '' : DateFormat('MM/yyyy').format(value);
  return [
    'View',
    if (view.preset == DatePreset.custom)
      '${month(view.from)} – ${month(view.to)}'
    else if (view.preset != DatePreset.all)
      _presetLabels[view.preset]!,
    if (!view.showReconciled) 'χωρίς συμφωνημένες',
  ].join(' · ');
}

class _ViewOptionsDialog extends StatefulWidget {
  const _ViewOptionsDialog({
    required this.initial,
    required this.firstYear,
    required this.lastYear,
    required this.onResetColumnWidths,
    required this.offersBalance,
  });

  final ViewOptions initial;

  /// The years the From/To lists offer.
  final int firstYear;
  final int lastYear;
  final VoidCallback onResetColumnWidths;

  /// A running balance exists only for one account.
  final bool offersBalance;

  @override
  State<_ViewOptionsDialog> createState() => _ViewOptionsDialogState();
}

class _ViewOptionsDialogState extends State<_ViewOptionsDialog> {
  late ViewOptions _view = widget.initial;

  void _set(ViewOptions view) => setState(() => _view = view);

  /// From/To as shown: the chosen preset's months, or all the years.
  (DateTime, DateTime) get _months =>
      _view.months(DateTime.now()) ??
      (DateTime(widget.firstYear), DateTime(widget.lastYear, 12));

  /// Choosing a month by hand makes the period a custom one; the other end
  /// follows when it would fall on the wrong side.
  void _setMonths({DateTime? from, DateTime? to}) {
    var (first, last) = _months;
    if (from != null) {
      first = from;
      if (last.isBefore(first)) last = first;
    }
    if (to != null) {
      last = to;
      if (first.isAfter(last)) first = last;
    }
    _set(_view.copyWith(preset: DatePreset.custom, from: first, to: last));
  }

  Widget _monthPicker(
    String label,
    DateTime value,
    ValueChanged<DateTime> onChanged,
  ) {
    final names = DateFormat('LLLL', 'el_GR');
    // A preset can reach a year without transactions (e.g. last year).
    final firstYear = math.min(widget.firstYear, value.year);
    final lastYear = math.max(widget.lastYear, value.year);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 40, child: Text(label)),
        DropdownButton<int>(
          key: ValueKey('view-$label-month'),
          value: value.month,
          items: [
            for (var month = 1; month <= 12; month++)
              DropdownMenuItem(
                value: month,
                child: Text(names.format(DateTime(2000, month))),
              ),
          ],
          onChanged: (month) => onChanged(DateTime(value.year, month!)),
        ),
        const SizedBox(width: 10),
        DropdownButton<int>(
          key: ValueKey('view-$label-year'),
          value: value.year,
          items: [
            for (var year = lastYear; year >= firstYear; year--)
              DropdownMenuItem(value: year, child: Text('$year')),
          ],
          onChanged: (year) => onChanged(DateTime(year!, value.month)),
        ),
      ],
    );
  }

  Widget _checkbox(String label, bool value, ValueChanged<bool> onChanged) =>
      CheckboxListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(label),
        value: value,
        onChanged: (checked) => onChanged(checked ?? false),
      );

  @override
  Widget build(BuildContext context) {
    final (from, to) = _months;
    return AlertDialog(
      title: const Text('Επιλογές προβολής'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _presetLabels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _view.preset == entry.key,
                      showCheckmark: false,
                      onSelected: (_) =>
                          _set(_view.copyWith(preset: entry.key)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  _monthPicker('Από', from, (value) => _setMonths(from: value)),
                  _monthPicker('Έως', to, (value) => _setMonths(to: value)),
                ],
              ),
              const Divider(height: 28),
              _checkbox(
                'Εμφάνιση συμφωνημένων συναλλαγών',
                _view.showReconciled,
                (value) => _set(_view.copyWith(showReconciled: value)),
              ),
              if (widget.offersBalance)
                _checkbox(
                  'Εμφάνιση τρέχοντος υπολοίπου',
                  _view.showBalance,
                  (value) => _set(_view.copyWith(showBalance: value)),
                ),
              _checkbox(
                'Εμφάνιση σημαιών',
                _view.showFlags,
                (value) => _set(_view.copyWith(showFlags: value)),
              ),
              _checkbox(
                'Εμφάνιση εικόνων',
                _view.showImages,
                (value) => _set(_view.copyWith(showImages: value)),
              ),
              _checkbox(
                'Εμφάνιση στήλης Memo',
                _view.showMemo,
                (value) => _set(_view.copyWith(showMemo: value)),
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
        OutlinedButton(
          onPressed: widget.onResetColumnWidths,
          child: const Text('Επαναφορά πλάτους στηλών'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _view),
          child: const Text('Εφαρμογή'),
        ),
      ],
    );
  }
}
