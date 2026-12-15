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
  });

  final List<WatchItem> items;
  final ({double? price, double? day}) Function(WatchItem) quote;
  final String Function(double) money;
  final VoidCallback onAdd;
  final void Function(WatchItem) onRemove;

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
          ],
        ),
      ),
    );
  }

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
