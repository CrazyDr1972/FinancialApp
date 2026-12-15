part of '../main.dart';

/// The funds followed without being held: their price and day's change, and
/// a button to add one. They also appear in the next purchase.
class _WatchlistCard extends StatelessWidget {
  const _WatchlistCard({
    required this.items,
    required this.quote,
    required this.money,
    required this.onAdd,
    required this.onRemove,
    required this.comparison,
    required this.heldNames,
    required this.period,
    required this.onPeriod,
  });

  final List<WatchItem> items;
  final ({double? price, double? day}) Function(WatchItem) quote;
  final String Function(double) money;
  final VoidCallback onAdd;
  final void Function(WatchItem) onRemove;

  /// The path of the followed funds and the held ones; null when there are
  /// fewer than two with prices over the period.
  final FundComparison? comparison;

  /// Names of the funds held, marked in the comparison.
  final Set<String> heldNames;
  final _Period period;
  final void Function(_Period) onPeriod;

  static const _colors = [
    Color(0xFF00696D),
    Color(0xFFC0392B),
    Color(0xFF7C3AED),
    Color(0xFFB45309),
    Color(0xFF1D4ED8),
    Color(0xFF1B7F3B),
    Color(0xFFDB2777),
    Color(0xFF52606D),
  ];

  @override
  Widget build(BuildContext context) {
    final grey = TextStyle(color: Colors.blueGrey.shade600, fontSize: 12);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'ETF προς παρακολούθηση',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('watch:add'),
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Προσθήκη'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Ταμεία που δεν έχεις ακόμα. Φαίνονται στη «Η επόμενη αγορά», '
              'και όταν τα αγοράσεις και εισαγάγεις το CSV (αν έχεις γράψει '
              'το ISIN) βγαίνουν από τη λίστα.',
              style: grey,
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Η λίστα είναι άδεια.', style: grey),
              )
            else
              for (final item in items) _row(item, grey),
            if (items.isNotEmpty) _comparisonView(grey),
          ],
        ),
      ),
    );
  }

  /// The funds' paths from the same day, with their gain and worst fall.
  Widget _comparisonView(TextStyle grey) {
    final result = comparison;
    final percent = NumberFormat('0.0', 'el_GR');
    String signed(double ratio) =>
        '${ratio > 0 ? '+' : ''}${percent.format(ratio * 100)}%';
    return Column(
      key: const ValueKey('watch:comparison'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Σύγκριση πορείας',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final option in _Period.values)
                  ChoiceChip(
                    label: Text(option.label),
                    selected: period == option,
                    onSelected: (_) => onPeriod(option),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (result == null)
          Text(
            'Χρειάζονται τουλάχιστον δύο ταμεία με τιμές στο διάστημα.',
            style: grey,
          )
        else ...[
          SizedBox(
            height: 220,
            child: _LineChart(
              level: 100,
              lines: [
                for (var i = 0; i < result.funds.length; i++)
                  _ChartLine(
                    result.funds[i].name,
                    _colors[i % _colors.length],
                    [
                      for (var j = 0; j < result.dates.length; j++)
                        (
                          date: result.dates[j],
                          price: result.funds[i].values[j],
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Table(
            columnWidths: const {
              1: IntrinsicColumnWidth(),
              2: IntrinsicColumnWidth(),
            },
            children: [
              TableRow(
                children: [
                  const SizedBox.shrink(),
                  _cell('Μεταβολή', grey, header: true),
                  _cell('Χειρότερη πτώση', grey, header: true),
                ],
              ),
              for (var i = 0; i < result.funds.length; i++)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        '${result.funds[i].name}'
                        '${heldNames.contains(result.funds[i].name) ? ' (το έχεις)' : ''}',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: _colors[i % _colors.length],
                        ),
                      ),
                    ),
                    _cell(signed(result.funds[i].change), grey),
                    _cell(
                      result.funds[i].worstFall == 0
                          ? '0%'
                          : signed(result.funds[i].worstFall),
                      grey,
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Από ${DateFormat('dd/MM/yyyy').format(result.dates.first)} έως '
            '${DateFormat('dd/MM/yyyy').format(result.dates.last)}, σε ευρώ, '
            'με αφετηρία 100. Η «χειρότερη πτώση» είναι η μεγαλύτερη '
            'πτώση από προηγούμενη κορυφή. Το παρελθόν δεν εγγυάται το '
            'μέλλον, και ένα νεότερο ταμείο δείχνει μικρότερο διάστημα.',
            style: grey,
          ),
        ],
      ],
    );
  }

  Widget _cell(String text, TextStyle grey, {bool header = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
    child: Text(
      text,
      textAlign: TextAlign.right,
      style: header ? grey.copyWith(fontWeight: FontWeight.w800) : null,
    ),
  );

  Widget _row(WatchItem item, TextStyle grey) {
    final q = quote(item);
    final day = q.day;
    return Padding(
      key: ValueKey('watch:${item.id}'),
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: item.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(
                    text:
                        '  ${item.symbol} · '
                        '${item.bonds ? 'Ομόλογα' : 'Μετοχές'}',
                    style: grey,
                  ),
                ],
              ),
            ),
          ),
          Text(q.price == null ? '—' : money(q.price!)),
          SizedBox(
            width: 80,
            child: Text(
              day == null
                  ? ''
                  : '${day > 0 ? '+' : ''}'
                        '${NumberFormat('0.00', 'el_GR').format(day * 100)}%',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: day == null || day.abs() < 0.00005
                    ? null
                    : day > 0
                    ? const Color(0xFF1B7F3B)
                    : const Color(0xFFC0392B),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Αφαίρεση',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => onRemove(item),
          ),
        ],
      ),
    );
  }
}

/// Asks for a fund to follow: name, Yahoo ticker, optional ISIN and class.
class _WatchDialog extends StatefulWidget {
  const _WatchDialog();

  @override
  State<_WatchDialog> createState() => _WatchDialogState();
}

class _WatchDialogState extends State<_WatchDialog> {
  String _name = '';
  String _symbol = '';
  String _isin = '';
  bool _bonds = false;

  @override
  Widget build(BuildContext context) {
    final ready = _symbol.trim().isNotEmpty;
    void submit() {
      if (!ready) return;
      Navigator.pop(
        context,
        WatchItem(
          name: _name.trim().isEmpty ? _symbol.trim() : _name.trim(),
          symbol: _symbol.trim().toUpperCase(),
          isin: _isin.trim().toUpperCase(),
          bonds: _bonds,
        ),
      );
    }

    return AlertDialog(
      title: const Text('ETF προς παρακολούθηση'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('watch:symbol'),
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Σύμβολο στο Yahoo Finance',
                helperText: 'π.χ. VWCE.DE. Η τιμή ελέγχεται πριν μπει.',
              ),
              onChanged: (value) => setState(() => _symbol = value),
              onSubmitted: (_) => submit(),
            ),
            TextField(
              key: const ValueKey('watch:name'),
              decoration: const InputDecoration(labelText: 'Όνομα'),
              onChanged: (value) => _name = value,
              onSubmitted: (_) => submit(),
            ),
            TextField(
              key: const ValueKey('watch:isin'),
              decoration: const InputDecoration(
                labelText: 'ISIN (προαιρετικό)',
                helperText: 'Για να βγει από τη λίστα όταν το αγοράσεις.',
              ),
              onChanged: (value) => _isin = value,
              onSubmitted: (_) => submit(),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Μετοχές')),
                ButtonSegment(value: true, label: Text('Ομόλογα')),
              ],
              selected: {_bonds},
              onSelectionChanged: (value) =>
                  setState(() => _bonds = value.first),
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
          onPressed: ready ? submit : null,
          child: const Text('Προσθήκη'),
        ),
      ],
    );
  }
}
