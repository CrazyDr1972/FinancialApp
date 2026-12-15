part of '../main.dart';

/// A holding as the plan sees it: what it is worth now, in euros.
class _PlanHolding {
  const _PlanHolding({
    required this.isin,
    required this.name,
    required this.value,
    this.price,
    this.assetClass,
  });

  final String isin;
  final String name;
  final double value;

  /// One unit in euros; null without a quote.
  final double? price;

  /// Set for a fund that is only followed: its class is the user's choice.
  final AssetClass? assetClass;
}

const _planKey = 'investment-plan';
const _classesKey = 'investment-classes';

/// Which funds the user buys: ISIN -> true/false. Without an entry, a fund is
/// bought unless it is American (ISIN starting with US: not a UCITS fund).
const _buyKey = 'investment-buy';

/// How far the scenarios are from the mix's own return, in percentage points.
const _worstOffset = -2.0;
const _goodOffset = 1.5;

/// The target split between stocks and bonds, and what the portfolio could
/// become with regular purchases. Settings are shared by the devices.
class _InvestmentPlanCard extends StatefulWidget {
  const _InvestmentPlanCard({
    required this.holdings,
    required this.currency,
    required this.settings,
    required this.onChanged,
  });

  final List<_PlanHolding> holdings;
  final NumberFormat currency;

  /// The shared settings (see `investment_settings`) and how to store one.
  final Map<String, String> settings;
  final void Function(String key, String value) onChanged;

  @override
  State<_InvestmentPlanCard> createState() => _InvestmentPlanCardState();
}

class _InvestmentPlanCardState extends State<_InvestmentPlanCard> {
  ProjectionPlan _plan = const ProjectionPlan();

  /// The amount typed for the next purchase; the monthly one until then.
  double? _buyAmount;

  /// What the user set per ISIN, over the guess from the name.
  Map<String, AssetClass> _classes = {};

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void didUpdateWidget(_InvestmentPlanCard old) {
    super.didUpdateWidget(old);
    if (old.settings[_planKey] != widget.settings[_planKey] ||
        old.settings[_classesKey] != widget.settings[_classesKey]) {
      _restore();
    }
  }

  /// Takes the plan and the classes from the shared settings.
  void _restore() {
    final plan = widget.settings[_planKey];
    final classes = widget.settings[_classesKey];
    setState(() {
      try {
        if (plan != null) {
          _plan = ProjectionPlan.fromJson(
            jsonDecode(plan) as Map<String, dynamic>,
          );
        }
        if (classes != null) {
          _classes = {
            for (final entry
                in (jsonDecode(classes) as Map<String, dynamic>).entries)
              entry.key: entry.value == 'bonds'
                  ? AssetClass.bonds
                  : AssetClass.stocks,
          };
        }
      } on FormatException {
        // Unreadable settings: keep the defaults.
      }
    });
  }

  void _change(ProjectionPlan plan) {
    setState(() => _plan = plan);
    widget.onChanged(_planKey, jsonEncode(plan.toJson()));
  }

  AssetClass _classOf(_PlanHolding holding) =>
      _classes[holding.isin] ??
      holding.assetClass ??
      assetClassOf(holding.name);

  void _toggle(_PlanHolding holding) {
    final next = _classOf(holding) == AssetClass.bonds
        ? AssetClass.stocks
        : AssetClass.bonds;
    setState(() => _classes = {..._classes, holding.isin: next});
    widget.onChanged(
      _classesKey,
      jsonEncode({
        for (final entry in _classes.entries)
          entry.key: entry.value == AssetClass.bonds ? 'bonds' : 'stocks',
      }),
    );
  }

  String _money(double euro) => widget.currency.format(euro);

  static final _percentFormat = NumberFormat('0.#', 'el_GR');

  @override
  Widget build(BuildContext context) {
    var stocks = 0.0;
    var bonds = 0.0;
    for (final holding in widget.holdings) {
      if (_classOf(holding) == AssetClass.bonds) {
        bonds += holding.value;
      } else {
        stocks += holding.value;
      }
    }
    final gap = AllocationGap(
      stocks: stocks,
      bonds: bonds,
      targetStockShare: _plan.stockShare,
    );
    final grey = TextStyle(color: Colors.blueGrey.shade600, fontSize: 12);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Στόχος κατανομής και προσομοίωση',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Υποθέσεις και όχι προβλέψεις: οι αποδόσεις δεν είναι '
              'εγγυημένες, και δεν περιλαμβάνονται φόροι και έξοδα.',
              style: grey,
            ),
            const SizedBox(height: 14),
            _allocation(gap),
            const SizedBox(height: 14),
            _purchase(),
            const SizedBox(height: 18),
            _inputs(),
            const SizedBox(height: 18),
            _projection(gap.total),
          ],
        ),
      ),
    );
  }

  Widget _allocation(AllocationGap gap) {
    final share = gap.stockShare;
    final grey = TextStyle(color: Colors.blueGrey.shade600, fontSize: 12);
    final months = gap.monthsToTarget(_plan.monthly);
    final String advice;
    if (share == null) {
      advice = '';
    } else if (gap.bondsToAdd >= 1) {
      advice =
          'Για τον στόχο λείπουν περίπου ${_money(gap.bondsToAdd)} ομόλογα '
          '(χωρίς να πουληθούν μετοχές). '
          '${_monthsText(months, 'ομόλογα')}';
    } else if (gap.stocksToAdd >= 1) {
      advice =
          'Για τον στόχο λείπουν περίπου ${_money(gap.stocksToAdd)} μετοχές '
          '(χωρίς να πουληθούν ομόλογα). '
          '${_monthsText(months, 'μετοχές')}';
    } else {
      advice = 'Η κατανομή είναι στον στόχο.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'Στόχος μετοχών ',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            Expanded(
              child: Slider(
                value: _plan.stockShare,
                min: 0,
                max: 100,
                divisions: 20,
                label:
                    '${_percentFormat.format(_plan.stockShare)}% μετοχές / '
                    '${_percentFormat.format(100 - _plan.stockShare)}% ομόλογα',
                onChanged: (value) =>
                    _change(_plan.copyWith(stockShare: value)),
              ),
            ),
            SizedBox(
              width: 150,
              child: Text(
                '${_percentFormat.format(_plan.stockShare)}% μετοχές / '
                '${_percentFormat.format(100 - _plan.stockShare)}% ομόλογα',
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        if (share != null) ...[
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 14,
              child: LayoutBuilder(
                builder: (context, constraints) => Stack(
                  children: [
                    Container(color: const Color(0xFFB7C4D1)),
                    Container(
                      width: constraints.maxWidth * share / 100,
                      color: const Color(0xFF00696D),
                    ),
                    Positioned(
                      left: constraints.maxWidth * _plan.stockShare / 100 - 1,
                      top: 0,
                      bottom: 0,
                      child: Container(
                        width: 2,
                        color: const Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Τώρα: ${_percentFormat.format(share)}% μετοχές '
            '(${_money(gap.stocks)}) · '
            '${_percentFormat.format(100 - share)}% ομόλογα '
            '(${_money(gap.bonds)}). Η πορτοκαλί γραμμή είναι ο στόχος. '
            '$advice',
            style: grey,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Κατηγορία (πάτησε για αλλαγή):', style: grey),
            for (final holding in widget.holdings)
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  '${holding.name} · '
                  '${_classOf(holding) == AssetClass.bonds ? 'Ομόλογα' : 'Μετοχές'}',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _toggle(holding),
              ),
          ],
        ),
      ],
    );
  }

  Map<String, bool> _buyChoices() {
    try {
      final text = widget.settings[_buyKey];
      if (text == null) return const {};
      return {
        for (final entry in (jsonDecode(text) as Map<String, dynamic>).entries)
          entry.key: entry.value == true,
      };
    } on FormatException {
      return const {};
    }
  }

  bool _isBought(_PlanHolding holding, Map<String, bool> choices) =>
      choices[holding.isin] ?? !holding.isin.toUpperCase().startsWith('US');

  void _setBought(_PlanHolding holding, bool value) {
    final choices = {..._buyChoices(), holding.isin: value};
    widget.onChanged(_buyKey, jsonEncode(choices));
  }

  /// Where the next purchase should go, to come closest to the target mix
  /// without selling anything.
  Widget _purchase() {
    final grey = TextStyle(color: Colors.blueGrey.shade600, fontSize: 12);
    final choices = _buyChoices();
    final amount = _buyAmount ?? _plan.monthly;
    final candidates = [
      for (final holding in widget.holdings)
        BuyCandidate(
          isin: holding.isin,
          name: holding.name,
          assetClass: _classOf(holding),
          value: holding.value,
          price: holding.price,
          allowed: _isBought(holding, choices),
        ),
    ];
    final plan = planPurchase(
      amount: amount,
      targetStockShare: _plan.stockShare,
      candidates: candidates,
    );
    var stocks = 0.0;
    var bonds = 0.0;
    for (final candidate in candidates) {
      if (candidate.assetClass == AssetClass.bonds) {
        bonds += candidate.value;
      } else {
        stocks += candidate.value;
      }
    }
    for (final line in plan.lines) {
      final bondLine = candidates
          .firstWhere((c) => c.isin == line.isin)
          .assetClass;
      if (bondLine == AssetClass.bonds) {
        bonds += line.cost;
      } else {
        stocks += line.cost;
      }
    }
    final total = stocks + bonds;
    return ExpansionTile(
      key: const ValueKey('plan:purchase'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      initiallyExpanded: true,
      title: const Text(
        'Η επόμενη αγορά',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _field(
              'Ποσό αγοράς',
              amount,
              (v) => setState(() => _buyAmount = v.clamp(0, 1e7).toDouble()),
              suffix: '€',
              width: 140,
            ),
            Text('Αγοράζεις από:', style: grey),
            for (final holding in widget.holdings)
              FilterChip(
                visualDensity: VisualDensity.compact,
                label: Text(holding.name, style: const TextStyle(fontSize: 12)),
                selected: _isBought(holding, choices),
                onSelected: (value) => _setBought(holding, value),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (plan.lines.isEmpty)
          Text(
            amount <= 0
                ? 'Βάλε ένα ποσό.'
                : 'Δεν βγαίνει αγορά: κανένα από τα επιλεγμένα ETF δεν έχει '
                      'τιμή ή το ποσό δεν φτάνει για ένα τεμάχιο.',
            key: const ValueKey('plan:purchase-empty'),
          )
        else
          for (final line in plan.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${line.shares} τεμ. ${line.name} ≈ ${_money(line.cost)}',
                key: ValueKey('plan:buy:${line.isin}'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
        const SizedBox(height: 6),
        Text(
          'Με τον στόχο, από τα ${_money(amount)} στις μετοχές πάνε '
          '${_money(plan.stockBudget)} και στα ομόλογα '
          '${_money(plan.bondBudget)}. '
          '${plan.unplaced >= 1 ? 'Δεν έχεις επιλεγμένο ETF για ${_money(plan.unplaced)}: πρόσθεσε ένα ή άφησέ τα. ' : ''}'
          'Περισσεύουν ${_money(plan.leftover)}, γιατί αγοράζονται ολόκληρα '
          'τεμάχια. '
          '${total > 0 ? 'Μετά την αγορά: ${_percentFormat.format(stocks / total * 100)}% μετοχές, ${_percentFormat.format(bonds / total * 100)}% ομόλογα.' : ''}',
          style: grey,
        ),
        Text(
          'Δεν πουλάει τίποτα και δεν υπολογίζει προμήθειες. Οι τιμές είναι οι '
          'τελευταίες που ανανεώθηκαν, και η αγορά γίνεται στην Degiro.',
          style: grey,
        ),
      ],
    );
  }

  String _monthsText(int? months, String what) {
    if (months == null) return 'Βάλε μηνιαίο ποσό για να φανεί ο χρόνος.';
    if (months == 0) return '';
    return 'Με ${_money(_plan.monthly)} τον μήνα όλο σε $what: '
        '${months > 12 ? '${months ~/ 12} έτη ${months % 12} μήνες' : '$months μήνες'}.';
  }

  /// A number typed with a comma or a dot.
  static double? _parse(String text) =>
      double.tryParse(text.trim().replaceAll(',', '.'));

  Widget _field(
    String label,
    double value,
    void Function(double) onValue, {
    String? suffix,
    double width = 120,
  }) => SizedBox(
    width: width,
    child: TextFormField(
      key: ValueKey(label),
      initialValue: _percentFormat.format(value),
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (text) {
        final parsed = _parse(text);
        if (parsed != null) onValue(parsed);
      },
    ),
  );

  Widget _inputs() => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      _field(
        'Μηνιαία αγορά',
        _plan.monthly,
        (v) => _change(_plan.copyWith(monthly: v.clamp(0, 1e6).toDouble())),
        suffix: '€',
        width: 140,
      ),
      _field(
        'Έτη',
        _plan.years.toDouble(),
        (v) => _change(_plan.copyWith(years: v.round().clamp(1, 60))),
        width: 90,
      ),
      _field(
        'Απόδοση μετοχών',
        _plan.stockReturn,
        (v) => _change(_plan.copyWith(stockReturn: v)),
        suffix: '% / έτος',
        width: 160,
      ),
      _field(
        'Απόδοση ομολόγων',
        _plan.bondReturn,
        (v) => _change(_plan.copyWith(bondReturn: v)),
        suffix: '% / έτος',
        width: 160,
      ),
      _field(
        'Πληθωρισμός',
        _plan.inflation,
        (v) => _change(_plan.copyWith(inflation: v)),
        suffix: '% / έτος',
        width: 150,
      ),
    ],
  );

  /// Fixes today's path to compare with later, and shows how far ahead or
  /// behind it the portfolio is.
  Widget _baselineControls(
    double start,
    FixedPath? baseline,
    double? expectedNow,
  ) {
    final format = DateFormat('dd/MM/yyyy');
    Future<void> fix() async {
      if (baseline != null) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Νέα αρχική πορεία'),
            content: Text(
              'Η πορεία από ${format.format(baseline.date)} θα αντικατασταθεί '
              'από μια νέα, που ξεκινά σήμερα με ${_money(start)}.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Άκυρο'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Αντικατάσταση'),
              ),
            ],
          ),
        );
        if (ok != true) return;
      }
      final today = DateTime.now();
      _change(
        _plan.copyWith(
          baseline: FixedPath(
            date: DateTime(today.year, today.month, today.day),
            start: start,
            monthly: _plan.monthly,
            returnPercent: _plan.mixReturn,
            years: _plan.years,
          ),
        ),
      );
    }

    final grey = TextStyle(color: Colors.blueGrey.shade600, fontSize: 12);
    final behind = expectedNow == null ? 0.0 : start - expectedNow;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('plan:fix-baseline'),
                onPressed: start > 0 ? fix : null,
                icon: const Icon(Icons.push_pin_outlined, size: 18),
                label: Text(
                  baseline == null
                      ? 'Κλείδωμα αρχικής πορείας'
                      : 'Νέα αρχική πορεία από σήμερα',
                ),
              ),
              if (baseline != null)
                TextButton(
                  onPressed: () => _change(_plan.copyWith(clearBaseline: true)),
                  child: const Text('Αφαίρεση'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (baseline == null)
            Text(
              'Τώρα ο ορίζοντας είναι πάντα ${_plan.years} έτη από σήμερα. '
              'Με το κλείδωμα γίνεται σταθερή ημερομηνία και η πορεία '
              'σημειώνεται στο γράφημα, για να βλέπεις αν είσαι μπροστά ή '
              'πίσω.',
              style: grey,
            )
          else ...[
            Text(
              'Αρχική πορεία από ${format.format(baseline.date)}: '
              '${_money(baseline.start)}, ${_money(baseline.monthly)} τον '
              'μήνα, ${_percentFormat.format(baseline.returnPercent)}% '
              'απόδοση, έως ${format.format(baseline.end)} '
              '(${_money(baseline.valueAt(baseline.years * 12))}).',
              style: grey,
            ),
            Text(
              'Σήμερα η αρχική πορεία έδινε ${_money(expectedNow!)} και η '
              'αξία είναι ${_money(start)}: '
              '${behind.abs() < 0.5
                  ? 'ακριβώς στην πορεία'
                  : behind > 0
                  ? 'μπροστά κατά ${_money(behind)}'
                  : 'πίσω κατά ${_money(-behind)}'}.',
              key: const ValueKey('plan:baseline-status'),
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: behind.abs() < 0.5
                    ? null
                    : behind > 0
                    ? const Color(0xFF1B7F3B)
                    : const Color(0xFFC0392B),
              ),
            ),
            Text(
              'Η ημερομηνία λήξης είναι σταθερή: οι «Έτη» δεν την αλλάζουν. '
              'Για αλλαγή, κλείδωσε νέα πορεία.',
              style: grey,
            ),
          ],
        ],
      ),
    );
  }

  Widget _projection(double start) {
    final mix = _plan.mixReturn;
    final scenarios = [
      ('Χειρότερο', mix + _worstOffset, const Color(0xFFC0392B)),
      ('Βασικό', mix, const Color(0xFF00696D)),
      ('Καλό', mix + _goodOffset, const Color(0xFF1B7F3B)),
    ];
    final today = DateTime.now();
    // With a fixed path the end is a date; else it is always years from now.
    final baseline = _plan.baseline;
    final months = baseline == null
        ? _plan.years * 12
        : monthsBetween(today, baseline.end);
    final elapsed = baseline == null ? 0 : monthsBetween(baseline.date, today);
    final results = [
      for (final scenario in scenarios)
        projectMonths(
          start: start,
          monthly: _plan.monthly,
          months: months,
          returnPercent: scenario.$2,
        ),
    ];
    final steps = results.first.months;
    List<PricePoint> line(List<double> values) => [
      for (var i = 0; i < values.length; i++)
        (
          date: DateTime(today.year, today.month + steps[i], today.day),
          price: values[i],
        ),
    ];
    final dateFormat = DateFormat('dd/MM/yyyy');
    final expectedNow = baseline?.valueAt(elapsed);
    final deposited = results.first.deposited;
    final number = NumberFormat('#,##0.0', 'el_GR');
    const header = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w800,
      color: Color(0xFF52606D),
    );
    Widget cell(String text, {TextStyle? style, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(
        text,
        textAlign: TextAlign.right,
        style: style ?? TextStyle(color: color),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _baselineControls(start, baseline, expectedNow),
        Text(
          baseline == null
              ? 'Μετά από ${_plan.years} έτη, με αρχικό ποσό ${_money(start)} '
                    'και ${_money(_plan.monthly)} τον μήνα '
                    '(σύνολο καταθέσεων ${_money(deposited.last)}):'
              : 'Στις ${dateFormat.format(baseline.end)} '
                    '(σε ${months ~/ 12} έτη και ${months % 12} μήνες), με '
                    'αρχικό ποσό ${_money(start)} και '
                    '${_money(_plan.monthly)} τον μήνα '
                    '(σύνολο καταθέσεων ${_money(deposited.last)}):',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 640),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              children: [
                TableRow(
                  children: [
                    cell('Σενάριο', style: header),
                    cell('Απόδοση / έτος', style: header),
                    cell('Αξία', style: header),
                    cell('Κέρδος', style: header),
                    cell('Σε σημερινά χρήματα', style: header),
                  ],
                ),
                for (var i = 0; i < scenarios.length; i++)
                  TableRow(
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color(0xFFE1E8EF))),
                    ),
                    children: [
                      cell(
                        scenarios[i].$1,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: scenarios[i].$3,
                        ),
                      ),
                      cell('${number.format(scenarios[i].$2)}%'),
                      cell(_money(results[i].last)),
                      cell(_money(results[i].gain)),
                      cell(
                        _money(
                          inTodaysMoney(
                            results[i].last,
                            _plan.inflation,
                            months / 12,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (steps.length > 1)
          SizedBox(
            height: 240,
            child: _LineChart(
              lines: [
                if (baseline != null)
                  _ChartLine(
                    'Αρχική πορεία',
                    const Color(0xFF7C3AED),
                    line([
                      for (final step in steps)
                        baseline.valueAt(elapsed + step),
                    ]),
                  ),
                _ChartLine(
                  'Καταθέσεις',
                  const Color(0xFF9AA5B1),
                  line(deposited),
                ),
                for (var i = 0; i < scenarios.length; i++)
                  _ChartLine(
                    scenarios[i].$1,
                    scenarios[i].$3,
                    line(results[i].values),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Text(
          'Χειρότερο και καλό σενάριο: ${number.format(_worstOffset)} και '
          '+${number.format(_goodOffset)} μονάδες στην απόδοση του μείγματος. '
          'Οι αγορές μοιράζονται όπως ο στόχος. Η πραγματική πορεία δεν θα '
          'είναι ομαλή, και μια μεγάλη πτώση λίγο πριν χρειαστείς τα χρήματα '
          'είναι ο μεγαλύτερος κίνδυνος.',
          style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 12),
        ),
      ],
    );
  }
}
