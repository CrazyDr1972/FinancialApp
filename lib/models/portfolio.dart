/// Investments: trades, price histories and what the holdings are worth.
library;

import 'dart:math' as math;

/// Quantities and prices are kept as whole millionths.
const microUnit = 1000000;

/// A purchase (positive quantity) or sale of a security.
class Trade {
  const Trade({
    required this.id,
    required this.isin,
    required this.date,
    required this.quantityMicro,
    required this.priceMicro,
    required this.currency,
    required this.totalCents,
    this.feeCents,
  });

  final String id;
  final String isin;
  final DateTime date;
  final int quantityMicro;

  /// Price per unit in [currency].
  final int priceMicro;
  final String currency;

  /// What it cost in euro cents, fees included: negative for a purchase.
  final int totalCents;

  /// The transaction fee inside [totalCents] (negative); null for rows
  /// imported before it was kept.
  final int? feeCents;

  double get quantity => quantityMicro / microUnit;
  double get price => priceMicro / microUnit;
}

/// A security that was traded, and where its price comes from.
class Security {
  const Security({
    required this.isin,
    required this.name,
    required this.currency,
    this.symbol = '',
  });

  final String isin;
  final String name;

  /// The currency it was bought in.
  final String currency;

  /// The price source's ticker, empty until one is found.
  final String symbol;

  Security withSymbol(String symbol) =>
      Security(isin: isin, name: name, currency: currency, symbol: symbol);
}

/// What the broker's account statement says beyond the trades.
enum CashKind {
  /// Money paid in (positive) or taken out.
  deposit,

  /// Dividends and other distributions of a security.
  dividend,

  /// Tax withheld from them.
  tax,

  /// Fees and interest of the account itself.
  fee,

  /// The cash in the account on the date (one row).
  balance,
}

class CashEntry {
  const CashEntry({
    required this.id,
    required this.kind,
    required this.date,
    required this.cents,
    this.isin = '',
  });

  final String id;
  final CashKind kind;
  final DateTime date;

  /// Euro cents, money into the account positive.
  final int cents;

  /// Empty for what concerns no security.
  final String isin;
}

/// The cents of [entries] of the [kinds], of one security if [isin] is given.
int cashTotal(
  Iterable<CashEntry> entries,
  Set<CashKind> kinds, {
  String? isin,
}) => entries
    .where((e) => kinds.contains(e.kind) && (isin == null || e.isin == isin))
    .fold(0, (sum, e) => sum + e.cents);

typedef PricePoint = ({DateTime date, double price});

/// Daily closing prices, oldest first; also used for exchange rates.
class PriceSeries {
  const PriceSeries({required this.currency, required this.points});

  final String currency;
  final List<PricePoint> points;

  double? get last => points.isEmpty ? null : points.last.price;

  /// The close before the last one.
  double? get previous =>
      points.length < 2 ? null : points[points.length - 2].price;

  /// The last close on or before [date].
  double? at(DateTime date) {
    var low = 0;
    var high = points.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (points[middle].date.isAfter(date)) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    return low == 0 ? null : points[low - 1].price;
  }
}

/// The exchange rate series a currency needs (units of it per euro), or null
/// for the euro. London quotes in pence (`GBp`) use the pound's.
String? fxSymbol(String currency) => switch (currency) {
  'EUR' => null,
  'GBp' || 'GBX' => 'EURGBP=X',
  _ => 'EUR$currency=X',
};

/// [price] in [currency] as euros on [date], or null without a rate.
double? inEuro(
  double price,
  String currency,
  Map<String, PriceSeries> rates, [
  DateTime? date,
]) {
  final symbol = fxSymbol(currency);
  if (symbol == null) return price;
  final series = rates[symbol];
  final rate = date == null ? series?.last : series?.at(date) ?? series?.last;
  if (rate == null || rate == 0) return null;
  final pence = currency == 'GBp' || currency == 'GBX';
  return (pence ? price / 100 : price) / rate;
}

/// What is held of one security.
class Holding {
  Holding();

  double quantity = 0;

  /// What the units held cost, in euro cents (average cost). Transaction
  /// fees are left out, as Degiro does.
  double costCents = 0;

  /// Average price paid per unit, in the trading currency.
  double averagePrice = 0;

  /// What sales brought over the cost of the units sold, in euro cents.
  double realisedCents = 0;

  /// The transaction fees of all the trades (negative).
  int feeCents = 0;

  void add(Trade trade) {
    feeCents += trade.feeCents ?? 0;
    if (trade.quantityMicro >= 0) {
      final total = quantity + trade.quantity;
      if (total > 0) {
        averagePrice =
            (averagePrice * quantity + trade.price * trade.quantity) / total;
      }
      quantity = total;
      costCents -= trade.totalCents - (trade.feeCents ?? 0);
    } else {
      final sold = math.min(quantity, -trade.quantity);
      if (quantity > 0) {
        final cost = costCents * sold / quantity;
        realisedCents += trade.totalCents - (trade.feeCents ?? 0) - cost;
        costCents -= cost;
      }
      quantity -= sold;
    }
    if (quantity < 1e-9) {
      quantity = 0;
      costCents = 0;
      averagePrice = 0;
    }
  }
}

/// By date. Within a day sales come first when enough was held before it (a
/// change of listing is a sale and a purchase of the same units, and must not
/// average the two), else purchases.
List<Trade> _inOrder(Iterable<Trade> trades) {
  final sorted = trades.toList()..sort((a, b) => a.date.compareTo(b.date));
  final held = <String, int>{};
  final result = <Trade>[];
  var start = 0;
  while (start < sorted.length) {
    var end = start;
    while (end < sorted.length && sorted[end].date == sorted[start].date) {
      end++;
    }
    final day = sorted.sublist(start, end);
    final sold = <String, int>{};
    for (final t in day) {
      if (t.quantityMicro < 0) {
        sold[t.isin] = (sold[t.isin] ?? 0) - t.quantityMicro;
      }
    }
    int rank(Trade t) {
      final salesFirst = (held[t.isin] ?? 0) >= (sold[t.isin] ?? 0);
      return (t.quantityMicro < 0) == salesFirst ? 0 : 1;
    }

    final ordered = [
      for (final t in day)
        if (rank(t) == 0) t,
      for (final t in day)
        if (rank(t) == 1) t,
    ];
    for (final t in ordered) {
      held[t.isin] = (held[t.isin] ?? 0) + t.quantityMicro;
    }
    result.addAll(ordered);
    start = end;
  }
  return result;
}

/// The holdings by ISIN after all [trades].
Map<String, Holding> holdingsOf(Iterable<Trade> trades) {
  final result = <String, Holding>{};
  for (final trade in _inOrder(trades)) {
    result.putIfAbsent(trade.isin, Holding.new).add(trade);
  }
  return result;
}

typedef PortfolioPoint = ({DateTime date, double value, double invested});

/// What the portfolio was worth and had cost, in euros, on every day with a
/// price since the first trade. [series] is by ISIN; securities without one
/// are left out of both figures.
List<PortfolioPoint> portfolioHistory(
  Iterable<Trade> trades,
  Map<String, PriceSeries> series,
  Map<String, PriceSeries> rates,
) {
  final ordered = _inOrder(trades.where((t) => series.containsKey(t.isin)));
  if (ordered.isEmpty) return const [];
  final first = ordered.first.date;
  final days = <DateTime>{
    for (final item in series.values)
      for (final point in item.points)
        if (!point.date.isBefore(first)) point.date,
    for (final trade in ordered) trade.date,
  }.toList()..sort();
  final holdings = <String, Holding>{};
  final result = <PortfolioPoint>[];
  var next = 0;
  for (final day in days) {
    while (next < ordered.length && !ordered[next].date.isAfter(day)) {
      final trade = ordered[next++];
      holdings.putIfAbsent(trade.isin, Holding.new).add(trade);
    }
    var value = 0.0;
    var invested = 0.0;
    for (final entry in holdings.entries) {
      final holding = entry.value;
      if (holding.quantity == 0) continue;
      final of = series[entry.key]!;
      final price = of.at(day);
      final euro = price == null
          ? null
          : inEuro(price, of.currency, rates, day);
      invested += holding.costCents / 100;
      // Before the first price the units count at their cost.
      value += euro == null ? holding.costCents / 100 : euro * holding.quantity;
    }
    result.add((date: day, value: value, invested: invested));
  }
  return result;
}
