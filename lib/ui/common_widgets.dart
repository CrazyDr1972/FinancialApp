part of '../main.dart';

class _Header extends StatelessWidget {
  const _Header({required this.onImport, required this.loading});
  final VoidCallback onImport;
  final bool loading;
  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xFF102A43),
    padding: const EdgeInsets.fromLTRB(28, 26, 28, 28),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 16,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Τα οικονομικά σου, καθαρά.',
              style: TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Εισήγαγε το ZIP export από το YNAB για να ξεκινήσεις.',
              style: TextStyle(color: Color(0xFFB8C7D8)),
            ),
          ],
        ),
        FilledButton.icon(
          onPressed: loading ? null : onImport,
          icon: loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.upload_file),
          label: Text(loading ? 'Εισαγωγή...' : 'Import ZIP'),
        ),
      ],
    ),
  );
}

class _PageTitle extends StatelessWidget {
  const _PageTitle({required this.title, required this.subtitle});
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 25,
          fontWeight: FontWeight.w800,
          color: Color(0xFF102A43),
        ),
      ),
      const SizedBox(height: 5),
      Text(subtitle, style: TextStyle(color: Colors.blueGrey.shade600)),
    ],
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.action});
  final String title;
  final String action;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Color(0xFF102A43),
        ),
      ),
      Text(action, style: TextStyle(color: Colors.blueGrey.shade600)),
    ],
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.horizontal = false,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  /// Icon beside the text, for one card per row on narrow screens.
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final avatar = CircleAvatar(
      backgroundColor: color.withValues(alpha: .12),
      foregroundColor: color,
      child: Icon(icon),
    );
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: horizontal
            ? Row(
                children: [
                  avatar,
                  const SizedBox(width: 14),
                  Expanded(child: text),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [avatar, text],
              ),
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.name, required this.balance});
  final String name;
  final double balance;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const CircleAvatar(
      radius: 12,
      backgroundColor: Color(0xFFE8F5F3),
      foregroundColor: Color(0xFF159A9C),
      child: Icon(Icons.account_balance, size: 13),
    ),
    title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
    trailing: Text(
      NumberFormat.currency(locale: 'el_GR', symbol: '€').format(balance),
      style: TextStyle(
        fontWeight: FontWeight.w800,
        color: balance < 0 ? const Color(0xFFD45D4C) : const Color(0xFF102A43),
      ),
    ),
  );
}

class _AccountGroupCard extends StatelessWidget {
  const _AccountGroupCard({
    required this.type,
    required this.entries,
    required this.collapsed,
    required this.onToggle,
  });
  final AccountType type;
  final List<MapEntry<String, double>> entries;
  final bool collapsed;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final color = accountTypeColor(type);
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: color.withValues(alpha: .12),
              foregroundColor: color,
              child: Icon(accountTypeIcon(type)),
            ),
            title: Text(
              accountTypeLabel(type),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: type == AccountType.personalDebts
                ? const Text('Δεν θεωρούνται αυτόματα μετρητά ή υποχρεώσεις')
                : type == AccountType.inactive
                ? const Text('Δεν συμμετέχουν στις ενεργές κατηγορίες')
                : Text('${entries.length} λογαριασμοί'),
            trailing: IconButton(
              tooltip: collapsed ? 'Ανάπτυξη' : 'Σύμπτυξη',
              icon: Icon(collapsed ? Icons.expand_more : Icons.expand_less),
              onPressed: () => onToggle(!collapsed),
            ),
          ),
          if (!collapsed)
            ...entries.map(
              (entry) => _AccountRow(name: entry.key, balance: entry.value),
            ),
        ],
      ),
    );
  }
}

class _SelectionActionBar extends StatelessWidget {
  const _SelectionActionBar({
    required this.count,
    required this.onClear,
    required this.onMenu,
  });
  final int count;
  final VoidCallback onClear;

  /// Opens the menu named `categorize`, `flag` or `more` below the button.
  final void Function(Offset position, String which) onMenu;

  Widget _button(IconData icon, String label, String which) => Builder(
    builder: (context) => TextButton.icon(
      onPressed: () {
        final box = context.findRenderObject() as RenderBox;
        onMenu(box.localToGlobal(Offset(0, box.size.height)), which);
      },
      icon: Icon(icon, color: Colors.white, size: 16),
      label: Text(label, style: const TextStyle(color: Colors.white)),
    ),
  );

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1D1D4F),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(
            color: Color(0x44000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onClear,
            tooltip: 'Καθαρισμός επιλογής',
            icon: const Icon(Icons.close, color: Colors.white, size: 16),
          ),
          Text(
            '$count ${count == 1 ? 'Transaction' : 'Transactions'}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 22),
          _button(Icons.category, 'Categorize', 'categorize'),
          _button(Icons.flag, 'Flag', 'flag'),
          _button(Icons.more_horiz, 'More', 'more'),
        ],
      ),
    ),
  );
}

class _TransactionGroupHeader extends StatelessWidget {
  const _TransactionGroupHeader({
    required this.title,
    required this.count,
    required this.collapsed,
    required this.onToggle,
  });
  final String title;
  final int count;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onToggle,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: const BoxDecoration(
        color: Color(0xFFF3F0E7),
        border: Border(
          top: BorderSide(color: Color(0xFFE0D9CA)),
          bottom: BorderSide(color: Color(0xFFE0D9CA)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            collapsed ? Icons.chevron_right : Icons.expand_more,
            color: Color(0xFF6B6254),
            size: 19,
          ),
          const SizedBox(width: 5),
          const Icon(
            Icons.calendar_month_outlined,
            size: 18,
            color: Color(0xFF6B6254),
          ),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          Text(
            count == 1 ? '1 συναλλαγή' : '$count συναλλαγές',
            style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
          ),
        ],
      ),
    ),
  );
}

class _AccountBalanceMetric extends StatelessWidget {
  const _AccountBalanceMetric({
    required this.label,
    required this.value,
    this.emphasized = false,
  });
  final String label;
  final String value;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 155,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: Colors.blueGrey.shade600)),
        const SizedBox(height: 5),
        Text(
          value,
          style: TextStyle(
            fontSize: emphasized ? 20 : 17,
            fontWeight: FontWeight.w800,
            color: emphasized
                ? const Color(0xFF159A9C)
                : const Color(0xFF102A43),
          ),
        ),
      ],
    ),
  );
}

class _BalanceOperator extends StatelessWidget {
  const _BalanceOperator({required this.operator});
  final String operator;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: Text(
      operator,
      style: TextStyle(fontSize: 20, color: Colors.blueGrey.shade400),
    ),
  );
}

class _CategoryBar extends StatelessWidget {
  const _CategoryBar({
    required this.name,
    required this.amount,
    required this.maximum,
    required this.currency,
  });
  final String name;
  final double amount;
  final double maximum;
  final NumberFormat currency;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            currency.format(amount),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: amount / maximum,
          minHeight: 10,
          backgroundColor: const Color(0xFFE8EEF3),
          color: const Color(0xFF159A9C),
        ),
      ),
    ],
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onImport});
  final VoidCallback onImport;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 56),
      child: Center(
        child: Column(
          children: [
            const Icon(Icons.upload_file, size: 54, color: Color(0xFF159A9C)),
            const SizedBox(height: 16),
            const Text(
              'Δεν υπάρχουν δεδομένα ακόμη',
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: Color(0xFF102A43),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Ξεκίνα εισάγοντας το ZIP export από το YNAB.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.blueGrey.shade600),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.upload_file),
              label: const Text('Εισαγωγή ZIP export'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFFFE8E5),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(message, style: const TextStyle(color: Color(0xFF9E3427))),
  );
}

/// Asks for the total of a duplicated transaction; returns it in cents.
class _DuplicateAmountDialog extends StatefulWidget {
  const _DuplicateAmountDialog({required this.initialCents});

  final int initialCents;

  @override
  State<_DuplicateAmountDialog> createState() => _DuplicateAmountDialogState();
}

class _DuplicateAmountDialogState extends State<_DuplicateAmountDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: _formatAmountInput(fromCents(widget.initialCents)),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text;
    final parsed = text.trim().isEmpty ? null : _parseAmountInput(text);
    if (parsed == null || parsed < 0) {
      setState(() => _error = 'Μη έγκυρο ποσό.');
      return;
    }
    Navigator.pop(context, toCents(parsed));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Αντιγραφή συναλλαγής'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(labelText: 'Νέο ποσό', errorText: _error),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Άκυρο'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Αντιγραφή')),
    ],
  );
}

/// One line of a grid cell; when it does not fit, hovering shows it whole.
class _CellText extends StatelessWidget {
  const _CellText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final label = Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
      final painter = TextPainter(
        text: TextSpan(text: text, style: DefaultTextStyle.of(context).style),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final hidden = painter.didExceedMaxLines;
      painter.dispose();
      return hidden
          ? Tooltip(
              message: text,
              waitDuration: const Duration(milliseconds: 300),
              constraints: const BoxConstraints(maxWidth: 480),
              child: label,
            )
          : label;
    },
  );
}

/// The list of a payee field is worked out once typing has stopped for a
/// second. An empty field lists everyone at once.
class _PayeeSearch {
  static const pause = Duration(seconds: 1);

  Timer? _timer;
  String? _text;
  FutureOr<List<String>> _matches = const [];

  /// Typing has not stopped yet: the list on screen is for an older text, so
  /// Enter must not pick from it.
  bool get pending => _timer?.isActive ?? false;

  FutureOr<List<String>> options(Iterable<String> payees, String text) {
    // The field also reports cursor moves; those do not restart the pause.
    if (text == _text) return _matches;
    _text = text;
    _timer?.cancel();
    if (text.trim().isEmpty) return _matches = matchingPayees(payees, text);
    // A search overtaken by more typing is never completed.
    final done = Completer<List<String>>();
    _timer = Timer(pause, () {
      final found = matchingPayees(payees, text);
      _matches = found;
      done.complete(found);
    });
    return _matches = done.future;
  }

  void reset() {
    _timer?.cancel();
    _text = null;
  }
}

/// Keeps a [_PayeeSearch] for as long as its field is on screen.
class _WithPayeeSearch extends StatefulWidget {
  const _WithPayeeSearch({required this.builder});
  final Widget Function(_PayeeSearch search) builder;

  @override
  State<_WithPayeeSearch> createState() => _WithPayeeSearchState();
}

class _WithPayeeSearchState extends State<_WithPayeeSearch> {
  final _search = _PayeeSearch();

  @override
  void dispose() {
    _search.reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_search);
}
