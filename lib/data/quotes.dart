/// Prices from Yahoo Finance's chart service (unofficial, no key) and ticker
/// lookup by ISIN from OpenFIGI. Only identifiers and tickers are sent.
library;

import 'dart:convert';
import 'dart:io';

import '../models/portfolio.dart';

/// GETs [uri], or POSTs [body] to it as JSON, and returns the reply.
typedef QuoteFetch = Future<String> Function(Uri uri, {String? body});

Future<String> fetchOverHttp(Uri uri, {String? body}) async {
  final client = HttpClient()..userAgent = 'Mozilla/5.0';
  try {
    Future<String> exchange() async {
      final request = body == null
          ? await client.getUrl(uri)
          : await client.postUrl(uri);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      return text;
    }

    return await exchange().timeout(const Duration(seconds: 30));
  } finally {
    client.close(force: true);
  }
}

/// The daily closes in a chart reply, or null if it has none.
PriceSeries? parseChart(String reply) {
  final chart = (jsonDecode(reply) as Map)['chart'] as Map?;
  final results = chart?['result'] as List?;
  if (results == null || results.isEmpty) return null;
  final result = results.first as Map;
  final meta = result['meta'] as Map;
  final offset = (meta['gmtoffset'] as num?)?.toInt() ?? 0;
  final times = result['timestamp'] as List? ?? const [];
  final quote = ((result['indicators'] as Map)['quote'] as List).first as Map;
  final closes = quote['close'] as List? ?? const [];
  final byDay = <DateTime, double>{};
  for (var i = 0; i < times.length && i < closes.length; i++) {
    final close = closes[i] as num?;
    if (close == null) continue;
    final at = DateTime.fromMillisecondsSinceEpoch(
      ((times[i] as num).toInt() + offset) * 1000,
      isUtc: true,
    );
    byDay[DateTime(at.year, at.month, at.day)] = close.toDouble();
  }
  // The latest trade: the daily row of the current day can still be empty.
  final latest = meta['regularMarketPrice'] as num?;
  final latestAt = (meta['regularMarketTime'] as num?)?.toInt();
  if (latest != null && latestAt != null) {
    final at = DateTime.fromMillisecondsSinceEpoch(
      (latestAt + offset) * 1000,
      isUtc: true,
    );
    byDay[DateTime(at.year, at.month, at.day)] = latest.toDouble();
  }
  if (byDay.isEmpty) return null;
  final days = byDay.keys.toList()..sort();
  return PriceSeries(
    currency: meta['currency'] as String? ?? '',
    points: [for (final day in days) (date: day, price: byDay[day]!)],
  );
}

/// OpenFIGI's exchange codes as Yahoo's ticker suffixes.
const _suffixes = {
  'GY': '.DE',
  'GR': '.DE',
  'NA': '.AS',
  'IM': '.MI',
  'LN': '.L',
  'GA': '.AT',
  'FP': '.PA',
  'US': '',
  'UN': '',
  'UP': '',
  'UQ': '',
  'UW': '',
};

/// The tickers an OpenFIGI reply offers, the likeliest first for a security
/// bought in [currency].
List<String> candidateSymbols(String reply, String currency, String isin) {
  final data = ((jsonDecode(reply) as List).first as Map)['data'] as List?;
  final symbols = <String>{
    for (final item in data ?? const [])
      if (_suffixes[(item as Map)['exchCode']] case final suffix?)
        '${item['ticker']}$suffix',
  };
  final preferred = switch (currency) {
    'EUR' => ['.DE', '.AS', '.MI', '.PA', '.AT'],
    // American listings of other countries' funds trade over the counter,
    // thinly: London first for those.
    'USD' => isin.startsWith('US') ? ['', '.L'] : ['.L', ''],
    'GBP' || 'GBX' => ['.L'],
    _ => <String>[],
  };
  int rank(String symbol) {
    final suffix = symbol.contains('.')
        ? symbol.substring(symbol.lastIndexOf('.'))
        : '';
    final index = preferred.indexOf(suffix);
    return index < 0 ? preferred.length : index;
  }

  return symbols.toList()..sort((a, b) {
    final by = rank(a) - rank(b);
    return by != 0 ? by : a.compareTo(b);
  });
}

/// Whether [series] is the thing bought in [trade]: the same currency and a
/// price close to what was paid that day.
bool matchesTrade(PriceSeries series, Trade trade) {
  final pence = series.currency == 'GBp';
  final currency = pence ? 'GBP' : series.currency;
  final paidIn = trade.currency == 'GBX' ? 'GBP' : trade.currency;
  if (currency != paidIn) return false;
  var price = series.at(trade.date);
  if (price == null) return false;
  if (pence && trade.currency == 'GBP') price /= 100;
  return (price / trade.price - 1).abs() < 0.12;
}

class QuoteClient {
  const QuoteClient([this.fetch = fetchOverHttp]);

  final QuoteFetch fetch;

  Future<PriceSeries?> series(String symbol) async => parseChart(
    await fetch(
      Uri.https('query1.finance.yahoo.com', '/v8/finance/chart/$symbol', {
        'range': '10y',
        'interval': '1d',
      }),
    ),
  );

  /// The ticker of [security], found by its ISIN and checked against
  /// [trade]; empty when none fits.
  Future<String> findSymbol(Security security, Trade trade) async {
    final reply = await fetch(
      Uri.https('api.openfigi.com', '/v3/mapping'),
      body: jsonEncode([
        {'idType': 'ID_ISIN', 'idValue': security.isin},
      ]),
    );
    final candidates = candidateSymbols(reply, trade.currency, security.isin);
    for (final symbol in candidates.take(8)) {
      try {
        final found = await series(symbol);
        if (found != null && matchesTrade(found, trade)) return symbol;
      } on HttpException {
        // Not a ticker the price source knows.
      }
    }
    return '';
  }
}

/// A price series as kept on the device, so the page works offline.
String encodeSeries(PriceSeries series) => jsonEncode({
  'currency': series.currency,
  'points': [
    for (final p in series.points)
      [p.date.year * 10000 + p.date.month * 100 + p.date.day, p.price],
  ],
});

PriceSeries decodeSeries(String text) {
  final json = jsonDecode(text) as Map;
  return PriceSeries(
    currency: json['currency'] as String,
    points: [
      for (final item in json['points'] as List)
        (
          date: DateTime(
            (item as List)[0] ~/ 10000,
            item[0] ~/ 100 % 100,
            item[0] % 100,
          ),
          price: (item[1] as num).toDouble(),
        ),
    ],
  );
}
