import 'package:financial_app/models/watchlist.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a list survives being stored and read', () {
    const items = [
      WatchItem(
        name: 'Bond fund',
        symbol: 'ABC.DE',
        isin: 'IE00TEST0001',
        bonds: true,
      ),
      WatchItem(name: 'World', symbol: 'XYZ.L'),
    ];
    final back = parseWatchlist(encodeWatchlist(items));
    expect(back.map((e) => e.symbol), ['ABC.DE', 'XYZ.L']);
    expect(back.first.bonds, isTrue);
    expect(back.first.id, 'IE00TEST0001');
    expect(back.last.id, 'W:XYZ.L');
  });

  test('bad data gives an empty list, a bad entry is skipped', () {
    expect(parseWatchlist(null), isEmpty);
    expect(parseWatchlist('not json'), isEmpty);
    expect(parseWatchlist('{"a":1}'), isEmpty);
    final mixed = parseWatchlist(
      '[1, {"name": "x"}, {"name": " ", "symbol": " abc.de "}]',
    );
    expect(mixed, hasLength(1));
    expect(mixed.single.symbol, 'ABC.DE');
    expect(mixed.single.name, 'ABC.DE');
  });
}
