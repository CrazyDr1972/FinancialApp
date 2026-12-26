part of '../main.dart';

// An amount typed as "10$" becomes euros at the rate of the transaction's day.
// The rates are the daily EUR/USD closes of the price source that the
// investments use; nothing about the transaction is sent.

/// How the rates are fetched; the home page sets it (tests replace it).
QuoteFetch _rateFetch = fetchOverHttp;

/// A number with the dollar sign after it.
final _dollarText = RegExp(r'^\s*([\d.,]+)\s*\$\s*$');

/// Fields that may still hold dollars: saving waits for them.
final _dollarFields = <TextEditingController>{};

bool get _hasUnconvertedDollars =>
    _dollarFields.any((field) => field.text.contains(r'$'));

({QuoteFetch fetch, DateTime at, Future<PriceSeries?> rates})? _dollarRates;

/// Dollars per euro on [day], or on the last day before it that has a price.
Future<({DateTime date, double price})?> _dollarRateOn(DateTime day) async {
  var cached = _dollarRates;
  if (cached == null ||
      cached.fetch != _rateFetch ||
      DateTime.now().difference(cached.at) > const Duration(hours: 1)) {
    cached = (
      fetch: _rateFetch,
      at: DateTime.now(),
      rates: QuoteClient(_rateFetch).series('EURUSD=X'),
    );
    _dollarRates = cached;
  }
  try {
    final series = await cached.rates;
    final limit = DateUtils.dateOnly(day);
    ({DateTime date, double price})? found;
    for (final point in series?.points ?? const []) {
      if (point.date.isAfter(limit)) break;
      found = point;
    }
    return found;
  } catch (_) {
    // Offline or refused: ask again next time.
    _dollarRates = null;
    return null;
  }
}

/// If [field] holds dollars, replaces them with euros at the rate of [day] and
/// says so. [apply] gets the new text.
Future<void> _convertDollars(
  BuildContext context,
  TextEditingController field,
  DateTime day,
  ValueChanged<String> apply,
) async {
  final text = field.text;
  final match = _dollarText.firstMatch(text);
  if (match == null) return;
  final dollars = _parseAmountInput(match.group(1)!);
  if (dollars == null) return;
  _dollarFields.add(field);
  final rate = await _dollarRateOn(day);
  // Gone, or typed over in the meantime.
  if (!context.mounted || field.text != text) return;
  final messenger = ScaffoldMessenger.maybeOf(context)?..hideCurrentSnackBar();
  if (rate == null) {
    messenger?.showSnackBar(
      const SnackBar(
        content: Text(
          'Δεν βρέθηκε ισοτιμία (υπάρχει σύνδεση;). Γράψτε το ποσό σε ευρώ.',
        ),
      ),
    );
    return;
  }
  final euros = _formatAmountInput(dollars / rate.price);
  field.value = TextEditingValue(
    text: euros,
    selection: TextSelection.collapsed(offset: euros.length),
  );
  _dollarFields.remove(field);
  apply(euros);
  messenger?.showSnackBar(
    SnackBar(
      content: Text(
        '${_formatAmountInput(dollars)} \$ = $euros € · ισοτιμία '
        '${DateFormat('dd/MM/yyyy').format(rate.date)}: 1 € = '
        '${NumberFormat('0.0000', 'el_GR').format(rate.price)} \$',
      ),
    ),
  );
}
