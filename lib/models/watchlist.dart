import 'dart:convert';

/// A fund the user follows without owning it. Its price comes from the
/// quote service by [symbol]; the list is stored as one shared setting.
class WatchItem {
  const WatchItem({
    required this.name,
    required this.symbol,
    this.isin = '',
    this.bonds = false,
  });

  final String name;

  /// The ticker on Yahoo Finance, in capitals.
  final String symbol;

  /// Optional; lets the list drop the fund once it is held.
  final String isin;

  /// Whether the fund counts as bonds (else stocks).
  final bool bonds;

  /// The key it goes by in the purchase plan and its settings.
  String get id => isin.isNotEmpty ? isin : 'W:$symbol';

  Map<String, Object> toJson() => {
    'name': name,
    'symbol': symbol,
    'isin': isin,
    'bonds': bonds,
  };

  static WatchItem? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final name = json['name'];
    final symbol = json['symbol'];
    if (name is! String || symbol is! String || symbol.trim().isEmpty) {
      return null;
    }
    final isin = json['isin'];
    final ticker = symbol.trim().toUpperCase();
    return WatchItem(
      name: name.trim().isEmpty ? ticker : name.trim(),
      symbol: ticker,
      isin: isin is String ? isin.trim().toUpperCase() : '',
      bonds: json['bonds'] == true,
    );
  }
}

/// The list kept in a setting; unreadable data gives an empty list.
List<WatchItem> parseWatchlist(String? text) {
  if (text == null || text.isEmpty) return const [];
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return const [];
    return [for (final entry in decoded) ?WatchItem.fromJson(entry)];
  } on FormatException {
    return const [];
  }
}

String encodeWatchlist(List<WatchItem> items) =>
    jsonEncode([for (final item in items) item.toJson()]);
