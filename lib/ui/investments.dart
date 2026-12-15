part of '../main.dart';

enum _Period {
  month('1Μ', 1),
  half('6Μ', 6),
  year('1Ε', 12),
  fiveYears('5Ε', 60),
  all('Όλα', 0);

  const _Period(this.label, this.months);

  final String label;
  final int months;

  /// The first day shown, or null for everything.
  DateTime? from(DateTime today) => months == 0
      ? null
      : DateTime(today.year, today.month - months, today.day);
}

/// How old cached prices may be before the page fetches them again.
const _pricesGoStaleAfter = Duration(minutes: 15);

/// The securities bought through Degiro and how they are doing.
class _InvestmentsPage extends StatefulWidget {
  const _InvestmentsPage({
    required this.repository,
    required this.revision,
    required this.write,
    required this.fetch,
    required this.currency,
    required this.tableMissing,
    required this.accounts,
    required this.applyValue,
  });

  final FinanceRepository repository;

  /// Changes when data arrives from another device.
  final int revision;

  /// Queues a database write, which then syncs.
  final void Function(Future<void> Function() write) write;
  final QuoteFetch fetch;
  final NumberFormat currency;
  final bool tableMissing;

  /// The accounts the value can be entered in.
  final List<String> accounts;

  /// Brings [account] to [targetCents]; false when the user refused.
  final Future<bool> Function(String account, int targetCents) applyValue;

  @override
  State<_InvestmentsPage> createState() => _InvestmentsPageState();
}

class _InvestmentsPageState extends State<_InvestmentsPage> {
  List<Trade> _trades = const [];

  /// From the account statement; empty until one is imported.
  List<CashEntry> _cash = const [];
  Map<String, Security> _securities = const {};

  /// By ticker, exchange rates included.
  Map<String, PriceSeries> _prices = const {};
  DateTime? _fetched;
  bool _loading = true;
  bool _fetching = false;
  String? _error;
  _Period _period = _Period.year;

  /// The period of the followed funds' comparison.
  _Period _comparePeriod = _Period.fiveYears;

  /// The ISIN the chart is about, or null for the whole portfolio.
  String? _selected;

  late final _client = QuoteClient(widget.fetch);

  /// The settings every device shares (see `investment_settings`).
  Map<String, String> _settings = const {};

  /// Keeps an account's balance at the value computed here.
  bool get _valueOn => _settings[_valueOnKey] == '1';
  String get _valueAccount => _settings[_valueAccountKey] ?? '';

  /// The target the user refused, so it is not asked again.
  int? _declined;

  static const _watchKey = 'investment-watch';
  static const _valueOnKey = 'investment-value-on';
  static const _valueAccountKey = 'investment-value-account';

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Stores a shared setting; it syncs to the other devices.
  void _saveSetting(String key, String value) {
    setState(() => _settings = {..._settings, key: value});
    widget.write(() => widget.repository.saveInvestmentSetting(key, value));
  }

  /// The settings, with those this computer kept before they were shared
  /// (SharedPreferences) handed over once, when the server has none.
  Future<Map<String, String>> _loadSettings() async {
    final stored = await widget.repository.loadInvestmentSettings();
    final preferences = await SharedPreferences.getInstance();
    final merged = {...stored};
    for (final key in [_valueOnKey, _valueAccountKey, _planKey, _classesKey]) {
      if (stored.containsKey(key)) continue;
      final old = preferences.get(key);
      final value = switch (old) {
        true => '1',
        false => '0',
        final String text => text,
        _ => null,
      };
      if (value == null) continue;
      merged[key] = value;
      widget.write(() => widget.repository.saveInvestmentSetting(key, value));
    }
    return merged;
  }

  /// The account the value goes to: the chosen one, else a Degiro-like one.
  String get _targetAccount {
    if (widget.accounts.contains(_valueAccount)) return _valueAccount;
    return widget.accounts.firstWhere(
      (a) => classifyAccount(a) == AccountType.investment,
      orElse: () => '',
    );
  }

  Future<void> _setValueOn(bool on) async {
    _saveSetting(_valueOnKey, on ? '1' : '0');
    _declined = null;
    await _pushValue();
  }

  Future<void> _setValueAccount(String account) async {
    _saveSetting(_valueAccountKey, account);
    _declined = null;
    await _pushValue();
  }

  /// What the account is worth, in cents: the holdings at their latest
  /// prices plus Degiro's cash. Null while a price or the cash is missing.
  int? _targetCents() {
    final balance = _cash.where((e) => e.kind == CashKind.balance).firstOrNull;
    if (balance == null || _trades.isEmpty) return null;
    final holdings = holdingsOf(_trades);
    var value = 0.0;
    for (final security in _securities.values) {
      final holding = holdings[security.isin];
      if (holding == null || holding.quantity <= 0) continue;
      final series = _seriesOf(security);
      final now = series?.last == null
          ? null
          : inEuro(series!.last!, series.currency, _prices);
      if (now == null) return null;
      value += now * holding.quantity;
    }
    return toCents(value) + balance.cents;
  }

  Future<void> _pushValue() async {
    final account = _targetAccount;
    final target = _targetCents();
    if (!_valueOn || account.isEmpty || target == null || !mounted) return;
    if (_declined == target) return;
    final done = await widget.applyValue(account, target);
    if (!done) _declined = target;
  }

  @override
  void didUpdateWidget(_InvestmentsPage old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) _load(fetch: false);
  }

  Future<void> _load({bool fetch = true}) async {
    final repository = widget.repository;
    final trades = await repository.loadTrades();
    final securities = await repository.loadSecurities();
    final money = await repository.loadCash();
    final cache = await repository.loadPrices();
    final settings = await _loadSettings();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _trades = trades;
      _securities = securities;
      _cash = money;
      _prices = cache.prices;
      _fetched = cache.fetched;
      _loading = false;
    });
    final stale =
        _fetched == null ||
        DateTime.now().difference(_fetched!) > _pricesGoStaleAfter;
    if (fetch && stale) {
      await _refresh();
    } else {
      await _pushValue();
    }
  }

  /// Finds missing tickers and fetches every price history.
  Future<void> _refresh() async {
    if (_fetching || _trades.isEmpty) return;
    setState(() {
      _fetching = true;
      _error = null;
    });
    final failed = <String>[];
    final prices = {..._prices};
    final repository = widget.repository;
    Future<void> get(String symbol, String name) async {
      try {
        final series = await _client.series(symbol);
        if (series == null) throw const FormatException('no prices');
        prices[symbol] = series;
        await repository.savePrices(symbol, series);
      } catch (_) {
        failed.add(name);
      }
    }

    for (var security in _securities.values.toList()) {
      if (security.symbol.isEmpty) {
        final latest = _trades.firstWhere((t) => t.isin == security.isin);
        try {
          final symbol = await _client.findSymbol(security, latest);
          if (symbol.isNotEmpty) {
            security = security.withSymbol(symbol);
            _storeSecurity(security);
          }
        } catch (_) {}
      }
      if (security.symbol.isEmpty) {
        failed.add(security.name);
      } else {
        await get(security.symbol, security.name);
      }
    }
    for (final item in _watch) {
      await get(item.symbol, item.name);
    }
    final rates = {
      for (final security in _securities.values)
        ?fxSymbol(prices[security.symbol]?.currency ?? security.currency),
      for (final item in _watch)
        ?fxSymbol(prices[item.symbol]?.currency ?? 'EUR'),
    };
    for (final symbol in rates) {
      await get(symbol, symbol);
    }
    if (!mounted) return;
    setState(() {
      _prices = prices;
      _fetched = DateTime.now();
      _fetching = false;
      _error = failed.isEmpty ? null : 'Χωρίς νέα τιμή: ${failed.join(', ')}';
    });
    await _pushValue();
  }

  void _storeSecurity(Security security) {
    if (mounted) {
      setState(() => _securities = {..._securities, security.isin: security});
    }
    widget.write(() => widget.repository.saveSecurity(security));
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (file == null || !mounted) return;
    final DegiroImport imported;
    try {
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      if (isDegiroAccount(text)) {
        await _importAccount(parseDegiroAccount(text), say);
        return;
      }
      imported = parseDegiroTransactions(text);
    } on FormatException {
      say('Το αρχείο δεν είναι Transactions.csv ή Account.csv της Degiro.');
      return;
    }
    final known = {for (final trade in _trades) trade.id: trade};
    final added = [
      for (final trade in imported.trades)
        if (!known.containsKey(trade.id)) trade,
    ];
    // Rows stored before the fee was kept get it now.
    final completed = [
      for (final trade in imported.trades)
        if (known[trade.id] case final old? when old.feeCents == null) trade,
    ];
    final completedIds = {for (final trade in completed) trade.id};
    final securities = [
      for (final security in imported.securities)
        if (!_securities.containsKey(security.isin)) security,
    ];
    widget.write(
      () => widget.repository.addInvestments([
        ...added,
        ...completed,
      ], securities),
    );
    if (!mounted) return;
    setState(() {
      _trades = [
        ...added,
        ...completed,
        for (final trade in _trades)
          if (!completedIds.contains(trade.id)) trade,
      ]..sort((a, b) => b.date.compareTo(a.date));
      _securities = {
        ..._securities,
        for (final security in securities) security.isin: security,
      };
    });
    say(
      added.isEmpty
          ? (completed.isEmpty
                ? 'Δεν υπάρχουν νέες συναλλαγές στο αρχείο.'
                : 'Συμπληρώθηκαν τα τέλη των συναλλαγών.')
          : 'Προστέθηκαν ${added.length} συναλλαγές.',
    );
    await _refresh();
  }

  Future<void> _importAccount(
    List<CashEntry> entries,
    void Function(String) say,
  ) async {
    final repository = widget.repository;
    final before = _cash.length;
    widget.write(() async {
      await repository.addCash(entries);
      final money = await repository.loadCash();
      if (!mounted) return;
      setState(() => _cash = money);
      final added = money.length - before;
      say(
        added > 0
            ? 'Προστέθηκαν $added κινήσεις λογαριασμού.'
            : 'Ο λογαριασμός ενημερώθηκε.',
      );
    });
  }

  Future<void> _editSymbol(Security security) async {
    var text = security.symbol;
    final symbol = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(security.name),
        content: SizedBox(
          width: 380,
          child: TextFormField(
            initialValue: text,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Σύμβολο στο Yahoo Finance',
              helperText:
                  'ISIN ${security.isin} · αγορά σε '
                  '${security.currency}. Κενό: αυτόματη αναζήτηση.',
              helperMaxLines: 2,
            ),
            onChanged: (value) => text = value,
            onFieldSubmitted: (value) => Navigator.pop(context, value),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Άκυρο'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text),
            child: const Text('Αποθήκευση'),
          ),
        ],
      ),
    );
    if (symbol == null || !mounted) return;
    _storeSecurity(security.withSymbol(symbol.trim().toUpperCase()));
    await _refresh();
  }

  String _money(double euro) => widget.currency.format(euro);

  String _signed(double euro) => '${euro > 0 ? '+' : ''}${_money(euro)}';

  static String _percent(double ratio) =>
      '${ratio > 0 ? '+' : ''}'
      '${NumberFormat('0.00', 'el_GR').format(ratio * 100)}%';

  static Color? _tone(double value) => value.abs() < 0.005
      ? null
      : value > 0
      ? const Color(0xFF1B7F3B)
      : const Color(0xFFC0392B);

  static final _quantity = NumberFormat('#,##0.####', 'el_GR');
  static final _price = NumberFormat('#,##0.00', 'el_GR');

  PriceSeries? _seriesOf(Security security) => _prices[security.symbol];

  @override
  Widget build(BuildContext context) {
    final holdings = holdingsOf(_trades);
    final held = [
      for (final security in _securities.values)
        if ((holdings[security.isin]?.quantity ?? 0) > 0) security,
    ]..sort((a, b) => a.name.compareTo(b.name));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _PageTitle(
          title: 'Επενδύσεις',
          subtitle: 'Τα ETF σου και πώς κινούνται.',
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _import,
              icon: const Icon(Icons.upload_file, size: 18),
              label: const Text('Εισαγωγή Degiro (CSV)'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const _InvestmentsHelpPage(),
                ),
              ),
              icon: const Icon(Icons.help_outline, size: 18),
              label: const Text('Βοήθεια'),
            ),
            OutlinedButton.icon(
              onPressed: _fetching || _trades.isEmpty ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(_fetching ? 'Λήψη τιμών…' : 'Ανανέωση τιμών'),
            ),
            if (_fetched != null)
              Text(
                'Τιμές: ${DateFormat('dd/MM HH:mm').format(_fetched!)}',
                style: TextStyle(color: Colors.blueGrey.shade600),
              ),
          ],
        ),
        if (widget.tableMissing)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Οι επενδύσεις δεν συγχρονίζονται ακόμα: τρέξτε το '
              'supabase/schema.sql στο Supabase.',
              style: TextStyle(color: Color(0xFFB45309)),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFFB45309)),
            ),
          ),
        if (_trades.isNotEmpty && widget.accounts.isNotEmpty) _valueRow(),
        const SizedBox(height: 16),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_trades.isEmpty)
          const Text(
            'Στην Degiro: Συναλλαγές → Εξαγωγή → CSV, με όλο το διάστημα. '
            'Μετά «Εισαγωγή Degiro (CSV)».',
          )
        else ...[
          _totals(held, holdings),
          const SizedBox(height: 16),
          _chartCard(),
          const SizedBox(height: 16),
          _table(held, holdings),
          const SizedBox(height: 16),
          _WatchlistCard(
            items: _watch,
            quote: _watchQuote,
            money: _money,
            onAdd: _addWatch,
            onRemove: _removeWatch,
            comparison: _comparison(held),
            heldNames: {for (final security in held) security.name},
            period: _comparePeriod,
            onPeriod: (value) => setState(() => _comparePeriod = value),
          ),
          const SizedBox(height: 16),
          _InvestmentPlanCard(
            holdings: _planHoldings(held, holdings),
            currency: widget.currency,
            settings: _settings,
            onChanged: _saveSetting,
          ),
        ],
      ],
    );
  }

  /// One unit's latest price in euros; null without a quote.
  double? _unitPrice(Security security) => _symbolPrice(security.symbol);

  double? _symbolPrice(String symbol) {
    final series = _prices[symbol];
    return series?.last == null
        ? null
        : inEuro(series!.last!, series.currency, _prices);
  }

  /// The funds followed and not held (one that was bought drops out).
  List<WatchItem> get _watch => [
    for (final item in parseWatchlist(_settings[_watchKey]))
      if (!_securities.containsKey(item.isin)) item,
  ];

  /// The held and the followed funds over the chosen period.
  FundComparison? _comparison(List<Security> held) {
    final funds = <({String name, PriceSeries series})>[
      for (final security in held)
        if (_prices[security.symbol] case final series?)
          (name: security.name, series: series),
      for (final item in _watch)
        if (_prices[item.symbol] case final series?)
          (name: item.name, series: series),
    ];
    return compareFunds(
      funds: funds,
      rates: _prices,
      from: _comparePeriod.from(DateTime.now()),
    );
  }

  /// A followed fund's price in euros and its change over the last day.
  ({double? price, double? day}) _watchQuote(WatchItem item) {
    final series = _prices[item.symbol];
    final price = _symbolPrice(item.symbol);
    final last = series?.last;
    final before = series?.previous;
    return (
      price: price,
      day: last == null || before == null || before == 0
          ? null
          : last / before - 1,
    );
  }

  Future<void> _addWatch() async {
    final item = await showDialog<WatchItem>(
      context: context,
      builder: (context) => const _WatchDialog(),
    );
    if (item == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    final current = parseWatchlist(_settings[_watchKey]);
    if (current.any((e) => e.id == item.id || e.symbol == item.symbol) ||
        _securities.containsKey(item.isin)) {
      say('Το ${item.symbol} υπάρχει ήδη.');
      return;
    }
    // A fund whose price cannot be read is not added.
    PriceSeries? series;
    try {
      series = await _client.series(item.symbol);
    } catch (_) {}
    if (series == null || series.last == null) {
      say('Δεν βρέθηκε τιμή για το ${item.symbol} στο Yahoo Finance.');
      return;
    }
    await widget.repository.savePrices(item.symbol, series);
    if (!mounted) return;
    setState(() => _prices = {..._prices, item.symbol: series!});
    _saveSetting(_watchKey, encodeWatchlist([...current, item]));
    // The exchange rate of a foreign fund comes with the next refresh.
    await _refresh();
  }

  void _removeWatch(WatchItem item) {
    final current = parseWatchlist(_settings[_watchKey]);
    _saveSetting(
      _watchKey,
      encodeWatchlist([
        for (final e in current)
          if (e.id != item.id) e,
      ]),
    );
  }

  /// What each security held is worth in euros; at its cost without a price.
  List<_PlanHolding> _planHoldings(
    List<Security> held,
    Map<String, Holding> holdings,
  ) => [
    for (final security in held)
      _PlanHolding(
        isin: security.isin,
        name: security.name,
        value: () {
          final holding = holdings[security.isin]!;
          final euro = _unitPrice(security);
          return euro == null
              ? holding.costCents / 100
              : euro * holding.quantity;
        }(),
        price: _unitPrice(security),
      ),
    for (final item in _watch)
      _PlanHolding(
        isin: item.id,
        name: item.name,
        value: 0,
        price: _symbolPrice(item.symbol),
        assetClass: item.bonds ? AssetClass.bonds : AssetClass.stocks,
      ),
  ];

  /// The switch that keeps an account's balance at the computed value.
  Widget _valueRow() {
    final selected = _targetAccount;
    final choices = [
      ...widget.accounts.where(
        (a) => classifyAccount(a) != AccountType.inactive,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Switch(
            key: const ValueKey('investment:value-switch'),
            value: _valueOn && selected.isNotEmpty,
            onChanged: selected.isEmpty ? null : _setValueOn,
          ),
          const Text('Ενημέρωση λογαριασμού με την αξία:'),
          if (choices.isNotEmpty)
            DropdownButton<String>(
              value: choices.contains(selected) ? selected : null,
              hint: const Text('Λογαριασμός'),
              items: [
                for (final account in choices)
                  DropdownMenuItem(value: account, child: Text(account)),
              ],
              onChanged: (value) {
                if (value != null) _setValueAccount(value);
              },
            ),
        ],
      ),
    );
  }

  Widget _totals(List<Security> held, Map<String, Holding> holdings) {
    var value = 0.0;
    var cost = 0.0;
    var day = 0.0;
    var unpriced = 0;
    for (final security in held) {
      final holding = holdings[security.isin]!;
      final series = _seriesOf(security);
      final now = series?.last == null
          ? null
          : inEuro(series!.last!, series.currency, _prices);
      if (now == null) {
        unpriced++;
        continue;
      }
      value += now * holding.quantity;
      cost += holding.costCents / 100;
      final before = series!.previous;
      final then = before == null
          ? null
          : inEuro(
              before,
              series.currency,
              _prices,
              series.points[series.points.length - 2].date,
            );
      if (then != null) day += (now - then) * holding.quantity;
    }
    final gain = value - cost;
    final balance = _cash.where((e) => e.kind == CashKind.balance).firstOrNull;
    final deposits = cashTotal(_cash, {CashKind.deposit}) / 100;
    final dividends = cashTotal(_cash, {CashKind.dividend, CashKind.tax}) / 100;
    // What the account is worth over what was paid into it, as Degiro's total.
    final overall = balance == null || unpriced > 0
        ? null
        : value + balance.cents / 100 - deposits;
    Widget total(String label, String text, {Color? color}) => Card(
      key: ValueKey('investment:$label'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: Colors.blueGrey.shade600)),
            const SizedBox(height: 4),
            Text(
              text,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (balance != null) ...[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              total('Αξία λογαριασμού', _money(value + balance.cents / 100)),
              total('Καταθέσεις', _money(deposits)),
              total(
                'Συνολικό κέρδος',
                overall == null
                    ? '—'
                    : '${_signed(overall)}'
                          '${deposits > 0 ? '  (${_percent(overall / deposits)})' : ''}',
                color: _tone(overall ?? 0),
              ),
              total('Μερίσματα (καθαρά)', _money(dividends)),
              total('Μετρητά', _money(balance.cents / 100)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Καταθέσεις, μερίσματα και μετρητά από το Account.csv, έως '
            '${DateFormat('dd/MM/yyyy').format(balance.date)}.',
            style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
          ),
          if (DateTime.now().difference(balance.date).inDays > 35)
            Padding(
              key: const ValueKey('investment:stale-account'),
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Το Account.csv είναι από '
                '${DateFormat('dd/MM/yyyy').format(balance.date)}: τα μετρητά, '
                'οι καταθέσεις και τα μερίσματα μπορεί να έχουν αλλάξει. '
                'Εισαγάγετε νέο.',
                style: const TextStyle(color: Color(0xFFB45309), fontSize: 12),
              ),
            ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            total('Αξία', _money(value)),
            total('Κόστος αγορών', _money(cost)),
            total(
              'Κέρδος',
              '${_signed(gain)}'
                  '${cost > 0 ? '  (${_percent(gain / cost)})' : ''}',
              color: _tone(gain),
            ),
            total('Τελευταία ημέρα', _signed(day), color: _tone(day)),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _trades.any((t) => t.feeCents == null)
                ? 'Εισαγάγετε ξανά το CSV, για να βγουν τα τέλη από το κόστος.'
                : 'Όπως στην Degiro: το κόστος δεν έχει τα τέλη συναλλαγής '
                      '(${_money(-_trades.fold<int>(0, (sum, t) => sum + t.feeCents!) / 100)}). '
                      'Το «Κέρδος» είναι το μη πραγματοποιημένο.'
                      '${balance == null ? ' Για συνολικό κέρδος και μερίσματα, εισαγάγετε και το Account.csv.' : ''}',
            style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
          ),
        ),
        if (unpriced > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Στα σύνολα λείπουν $unpriced χωρίς τιμή.',
              style: const TextStyle(color: Color(0xFFB45309)),
            ),
          ),
      ],
    );
  }

  Widget _chartCard() {
    final security = _securities[_selected];
    final from = _period.from(DateTime.now());
    bool shown(DateTime date) => from == null || !date.isBefore(from);
    final List<_ChartLine> lines;
    if (security == null) {
      final history = portfolioHistory(_trades, {
        for (final item in _securities.values) item.isin: ?_seriesOf(item),
      }, _prices).where((p) => shown(p.date)).toList();
      lines = [
        _ChartLine('Αξία', const Color(0xFF00696D), [
          for (final p in history) (date: p.date, price: p.value),
        ]),
        _ChartLine('Κόστος αγορών', const Color(0xFF9AA5B1), [
          for (final p in history) (date: p.date, price: p.invested),
        ]),
      ];
    } else {
      final series = _seriesOf(security);
      lines = [
        _ChartLine(
          'Τιμή (${series?.currency ?? ''})',
          const Color(0xFF00696D),
          [
            for (final p in series?.points ?? const <PricePoint>[])
              if (shown(p.date)) p,
          ],
        ),
      ];
    }
    final average = security == null
        ? null
        : holdingsOf(_trades)[security.isin]?.averagePrice;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        security?.name ?? 'Χαρτοφυλάκιο',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (security != null)
                      TextButton(
                        onPressed: () => setState(() => _selected = null),
                        child: const Text('Όλο το χαρτοφυλάκιο'),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final period in _Period.values)
                      ChoiceChip(
                        label: Text(period.label),
                        selected: _period == period,
                        onSelected: (_) => setState(() => _period = period),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 280,
              child: _LineChart(
                lines: lines,
                // The average price paid, for comparison.
                level: average == null || average == 0 ? null : average,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _table(List<Security> held, Map<String, Holding> holdings) {
    final from = _period.from(DateTime.now());
    const header = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w800,
      color: Color(0xFF52606D),
    );
    Widget cell(String text, {Color? color, TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Text(
        text,
        textAlign: TextAlign.right,
        style: style ?? TextStyle(color: color),
      ),
    );
    final rows = <TableRow>[
      TableRow(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text('ETF', style: header),
          ),
          for (final title in [
            'Τεμάχια',
            'Μέση αγορά',
            'Τιμή',
            'Ημέρα',
            'Περίοδος ${_period.label}',
            'Αξία',
            'Κέρδος',
            'Συνολικό',
          ])
            cell(title, style: header),
        ],
      ),
    ];
    for (final security in held) {
      final holding = holdings[security.isin]!;
      final series = _seriesOf(security);
      final last = series?.last;
      final euro = last == null
          ? null
          : inEuro(last, series!.currency, _prices);
      final value = euro == null ? null : euro * holding.quantity;
      final gain = value == null ? null : value - holding.costCents / 100;
      // With what was sold, the distributions net of tax and the fees.
      final overall = gain == null
          ? null
          : gain +
                (holding.realisedCents +
                        holding.feeCents +
                        cashTotal(_cash, {
                          CashKind.dividend,
                          CashKind.tax,
                        }, isin: security.isin)) /
                    100;
      final previous = series?.previous;
      final day = last == null || previous == null || previous == 0
          ? null
          : last / previous - 1;
      // Against the close at the start of the period, or the first one.
      final start = series == null || series.points.isEmpty
          ? null
          : from == null
          ? series.points.first.price
          : series.at(from) ?? series.points.first.price;
      final change = last == null || start == null || start == 0
          ? null
          : last / start - 1;
      rows.add(
        TableRow(
          decoration: BoxDecoration(
            color: _selected == security.isin ? const Color(0xFFE5ECFB) : null,
            border: const Border(top: BorderSide(color: Color(0xFFE1E8EF))),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => setState(() => _selected = security.isin),
                    child: Text(
                      security.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  InkWell(
                    onTap: () => _editSymbol(security),
                    child: Text(
                      security.symbol.isEmpty
                          ? 'Ορίστε σύμβολο τιμών'
                          : '${security.symbol} · ${security.isin}',
                      style: TextStyle(
                        fontSize: 11,
                        color: security.symbol.isEmpty
                            ? const Color(0xFFB45309)
                            : Colors.blueGrey.shade500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            cell(_quantity.format(holding.quantity)),
            cell('${_price.format(holding.averagePrice)} ${security.currency}'),
            cell(
              last == null ? '—' : '${_price.format(last)} ${series!.currency}',
            ),
            cell(day == null ? '—' : _percent(day), color: _tone(day ?? 0)),
            cell(
              change == null ? '—' : _percent(change),
              color: _tone(change ?? 0),
            ),
            cell(value == null ? '—' : _money(value)),
            cell(
              gain == null
                  ? '—'
                  : '${_signed(gain)}'
                        '${holding.costCents > 0 ? '\n${_percent(gain / (holding.costCents / 100))}' : ''}',
              color: _tone(gain ?? 0),
            ),
            cell(
              overall == null ? '—' : _signed(overall),
              color: _tone(overall ?? 0),
            ),
          ],
        ),
      );
    }
    final table = Table(
      columnWidths: const {0: FlexColumnWidth(2.4)},
      defaultColumnWidth: const FlexColumnWidth(),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: rows,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 980
              ? table
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(width: 980, child: table),
                ),
        ),
      ),
    );
  }
}

class _ChartLine {
  const _ChartLine(this.name, this.color, this.points);

  final String name;
  final Color color;
  final List<PricePoint> points;
}

/// Lines over time, with the values of the day under the mouse. The lines
/// share their dates.
class _LineChart extends StatefulWidget {
  const _LineChart({required this.lines, this.level});

  final List<_ChartLine> lines;

  /// A value marked with a dashed line.
  final double? level;

  @override
  State<_LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<_LineChart> {
  double? _pointer;

  static const _axisWidth = 64.0;

  @override
  Widget build(BuildContext context) {
    final points = widget.lines.first.points;
    if (points.length < 2) {
      return const Center(child: Text('Δεν υπάρχουν ακόμα τιμές.'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final plot = constraints.maxWidth - _axisWidth;
        final first = points.first.date;
        final span = points.last.date.difference(first).inHours;
        int? hovered;
        if (_pointer != null) {
          final at = ((_pointer! - _axisWidth) / plot).clamp(0.0, 1.0) * span;
          var best = double.infinity;
          for (var i = 0; i < points.length; i++) {
            final distance = (points[i].date.difference(first).inHours - at)
                .abs();
            if (distance < best) {
              best = distance;
              hovered = i;
            }
          }
        }
        final shown = hovered ?? points.length - 1;
        final number = NumberFormat('#,##0.00', 'el_GR');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 16,
              children: [
                Text(
                  DateFormat('dd/MM/yyyy').format(points[shown].date),
                  style: const TextStyle(fontSize: 12),
                ),
                for (final line in widget.lines)
                  if (shown < line.points.length)
                    Text(
                      '${line.name}: ${number.format(line.points[shown].price)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: line.color,
                      ),
                    ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: MouseRegion(
                onHover: (event) =>
                    setState(() => _pointer = event.localPosition.dx),
                onExit: (_) => setState(() => _pointer = null),
                child: CustomPaint(
                  painter: _LinePainter(
                    lines: widget.lines,
                    level: widget.level,
                    hovered: hovered,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.lines,
    required this.level,
    required this.hovered,
  });

  final List<_ChartLine> lines;
  final double? level;
  final int? hovered;

  @override
  void paint(Canvas canvas, Size size) {
    const left = _LineChartState._axisWidth;
    const bottom = 18.0;
    final height = size.height - bottom;
    final values = [
      for (final line in lines)
        for (final p in line.points) p.price,
      ?level,
    ];
    var low = values.reduce(math.min);
    var high = values.reduce(math.max);
    final margin = high == low ? 1.0 : (high - low) * 0.08;
    low -= margin;
    high += margin;
    final points = lines.first.points;
    final first = points.first.date;
    final span = math.max(1, points.last.date.difference(first).inHours);
    double x(DateTime date) =>
        left + (size.width - left) * date.difference(first).inHours / span;
    double y(double value) => height - height * (value - low) / (high - low);

    void write(String text, Offset at, {bool fromRight = false}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(fontSize: 11, color: Color(0xFF7B8794)),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      painter.paint(canvas, fromRight ? at.translate(-painter.width, 0) : at);
    }

    final grid = Paint()..color = const Color(0xFFE9EEF3);
    final whole = NumberFormat(high - low < 20 ? '#,##0.00' : '#,##0', 'el_GR');
    for (var i = 0; i <= 4; i++) {
      final value = low + (high - low) * i / 4;
      canvas.drawLine(
        Offset(left, y(value)),
        Offset(size.width, y(value)),
        grid,
      );
      write(
        whole.format(value),
        Offset(left - 8, y(value) - 7),
        fromRight: true,
      );
    }
    final date = DateFormat(span > 24 * 200 ? 'MM/yyyy' : 'dd/MM', 'el_GR');
    write(date.format(first), Offset(left, height + 4));
    write(
      date.format(points.last.date),
      Offset(size.width, height + 4),
      fromRight: true,
    );

    if (level != null) {
      final dash = Paint()
        ..color = const Color(0xFFB45309)
        ..strokeWidth = 1;
      for (var at = left; at < size.width; at += 8) {
        canvas.drawLine(
          Offset(at, y(level!)),
          Offset(math.min(at + 4, size.width), y(level!)),
          dash,
        );
      }
    }
    for (final line in lines) {
      final path = Path();
      for (var i = 0; i < line.points.length; i++) {
        final p = line.points[i];
        if (i == 0) {
          path.moveTo(x(p.date), y(p.price));
        } else {
          path.lineTo(x(p.date), y(p.price));
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = line.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }
    final at = hovered;
    if (at != null && at < points.length) {
      canvas.drawLine(
        Offset(x(points[at].date), 0),
        Offset(x(points[at].date), height),
        Paint()..color = const Color(0xFF9AA5B1),
      );
      for (final line in lines) {
        if (at < line.points.length) {
          canvas.drawCircle(
            Offset(x(line.points[at].date), y(line.points[at].price)),
            3.5,
            Paint()..color = line.color,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.lines != lines || old.level != level || old.hovered != hovered;
}
