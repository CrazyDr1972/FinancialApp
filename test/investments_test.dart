import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:financial_app/data/database.dart';
import 'package:financial_app/data/degiro_import.dart';
import 'package:financial_app/data/finance_repository.dart';
import 'package:financial_app/data/quotes.dart';
import 'package:financial_app/models/portfolio.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic data only: these securities do not exist.
const header =
    'Ημέρα,Ώρα,Προϊόν,Κωδικός ISIN,Χρηματιστήριο αναφοράς,Τόπος,Τεμάχια,'
    'Τιμή,,Τοπική αξία,,Αξία  EUR,Ισοτιμία,Autofx,Τέλη,Σύνολο  EUR,Κωδικός';

String line(
  String date,
  String quantity,
  String price,
  String total, {
  String isin = 'XX0000000001',
  String currency = 'EUR',
}) =>
    '$date,09:00,"TEST FUND, ACC",$isin,XXX,XXX,$quantity,"$price",$currency,'
    '"0,00",$currency,"0,00","0,0000","0,00","-1,00","$total",order';

final csv = [
  header,
  line('02-03-2026', '-1', '130,0000', '129,00'),
  line('02-02-2026', '2', '110,0000', '-221,00'),
  line('05-01-2026', '2', '100,0000', '-201,00'),
  line('05-01-2026', '2', '100,0000', '-201,00'),
].join('\r\n');

String chart(String currency, Map<DateTime, double> closes) => jsonEncode({
  'chart': {
    'result': [
      {
        'meta': {'currency': currency, 'gmtoffset': 3600},
        'timestamp': [
          for (final day in closes.keys)
            DateTime.utc(
                  day.year,
                  day.month,
                  day.day,
                  8,
                ).millisecondsSinceEpoch ~/
                1000,
        ],
        'indicators': {
          'quote': [
            {'close': closes.values.toList()},
          ],
        },
      },
    ],
  },
});

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('reads a Degiro export, keeping equal fills apart', () {
    final result = parseDegiroTransactions('\uFEFF$csv\r\n');
    expect(result.trades, hasLength(4));
    expect(result.trades.map((t) => t.id).toSet(), hasLength(4));
    expect(result.trades[1].totalCents, -22100);
    expect(result.trades[1].feeCents, -100);
    expect(result.trades[1].priceMicro, 110 * microUnit);
    expect(result.trades[1].date, DateTime(2026, 2, 2));
    expect(result.securities.single.name, 'TEST FUND, ACC');
    // The same file gives the same ids.
    expect(
      parseDegiroTransactions(csv).trades.map((t) => t.id),
      result.trades.map((t) => t.id),
    );
    expect(() => parseDegiroTransactions('a,b\n1,2'), throwsFormatException);
  });

  test('holdings keep their average cost through a sale', () {
    final holding = holdingsOf(
      parseDegiroTransactions(csv).trades,
    )['XX0000000001']!;
    expect(holding.quantity, 5);
    expect(holding.averagePrice, closeTo(103.333, 0.001));
    // 620 paid for 6 units, the fees left out.
    expect(holding.costCents, closeTo(62000 * 5 / 6, 0.001));
  });

  test('a change of listing does not average the old and new cost', () {
    Trade trade(String id, int day, int units, int price) => Trade(
      id: id,
      isin: 'X',
      date: DateTime(2026, 1, day),
      quantityMicro: units * microUnit,
      priceMicro: price * microUnit,
      currency: 'EUR',
      totalCents: -units * price * 100,
    );
    final holding = holdingsOf([
      trade('a', 1, 3, 100),
      trade('b', 2, 3, 80),
      trade('c', 2, -3, 80),
    ])['X']!;
    expect(holding.quantity, 3);
    expect(holding.averagePrice, 80);
    expect(holding.costCents, 24000);
    // Bought and sold on the same day with nothing held before.
    expect(
      holdingsOf([trade('d', 1, -2, 90), trade('e', 1, 2, 80)])['X']!.quantity,
      0,
    );
  });

  test('the history converts to euros with the day\'s rate', () {
    final trade = Trade(
      id: 't',
      isin: 'X',
      date: DateTime(2026, 1, 5),
      quantityMicro: 2 * microUnit,
      priceMicro: 100 * microUnit,
      currency: 'USD',
      totalCents: -16000,
    );
    final history = portfolioHistory(
      [trade],
      {
        'X': PriceSeries(
          currency: 'USD',
          points: [
            (date: DateTime(2026, 1, 5), price: 100),
            (date: DateTime(2026, 1, 6), price: 150),
          ],
        ),
      },
      {
        'EURUSD=X': PriceSeries(
          currency: 'USD',
          points: [
            (date: DateTime(2026, 1, 1), price: 1.25),
            (date: DateTime(2026, 1, 6), price: 1.5),
          ],
        ),
      },
    );
    expect(history.map((p) => p.value), [160, 200]);
    expect(history.map((p) => p.invested), [160, 160]);
    expect(
      inEuro(500, 'GBp', {
        'EURGBP=X': PriceSeries(
          currency: 'GBP',
          points: [(date: DateTime(2026), price: 0.8)],
        ),
      }),
      6.25,
    );
  });

  test('finds the ticker whose price matches what was paid', () async {
    final day = DateTime(2026, 1, 5);
    final asked = <String>[];
    final client = QuoteClient((uri, {body}) async {
      if (body != null) {
        return jsonEncode([
          {
            'data': [
              {'ticker': 'TST', 'exchCode': 'LN'},
              {'ticker': 'TST', 'exchCode': 'GY'},
              {'ticker': 'TSTA', 'exchCode': 'NA'},
              {'ticker': 'TST', 'exchCode': 'XX'},
            ],
          },
        ]);
      }
      final symbol = uri.pathSegments.last;
      asked.add(symbol);
      // Another currency in London, another price in Germany.
      return switch (symbol) {
        'TSTA.AS' => chart('EUR', {day: 101}),
        'TST.DE' => chart('EUR', {day: 40}),
        _ => chart('USD', {day: 100}),
      };
    });
    final trade = parseDegiroTransactions(csv).trades.last;
    final symbol = await client.findSymbol(
      const Security(isin: 'XX0000000001', name: 'Test', currency: 'EUR'),
      trade,
    );
    expect(symbol, 'TSTA.AS');
    expect(asked, ['TST.DE', 'TSTA.AS']);
  });

  test('the latest trade stands for a day without a close', () {
    final reply = jsonDecode(chart('EUR', {DateTime(2026, 1, 5): 100})) as Map;
    final meta = ((reply['chart'] as Map)['result'] as List).first['meta'];
    meta['regularMarketPrice'] = 90;
    meta['regularMarketTime'] =
        DateTime.utc(2026, 1, 6, 12).millisecondsSinceEpoch ~/ 1000;
    final series = parseChart(jsonEncode(reply))!;
    expect(series.last, 90);
    expect(series.previous, 100);
  });

  test('reads deposits, dividends in euros and the cash', () async {
    String entry(
      String date,
      String description,
      String currency,
      String amount, {
      String isin = '',
      String rate = '',
      String balance = '0,00',
    }) =>
        '$date,09:00,$date,,$isin,$description,"$rate",$currency,"$amount",'
        'EUR,"$balance",';
    final account = [
      'a,b,c,d,e,f,g,h,i,j,k,l',
      entry(
        '06-03-2026',
        'Degiro Cash Sweep Transfer',
        'EUR',
        '-1,00',
        balance: '12,50',
      ),
      entry(
        '05-03-2026',
        'Ανάληψη Αγοράς Συναλλάγματος',
        'USD',
        '-8,50',
        rate: '1,2500',
      ),
      entry('04-03-2026', 'Φόρος Μερίσματος', 'USD', '-1,50', isin: 'X'),
      entry('04-03-2026', 'Μέρισμα', 'USD', '10,00', isin: 'X'),
      entry(
        '02-02-2026',
        'DEGIRO Exchange Connection Fee 2026',
        'EUR',
        '-2,50',
      ),
      entry('01-01-2026', 'flatex Deposit', 'EUR', '500,00'),
      entry('01-01-2026', 'Κατάθεση', 'EUR', '100,00'),
      entry('01-01-2026', 'Τέλη συναλλαγής και/ή αμοιβές', 'EUR', '-1,00'),
    ].join('\n');
    expect(isDegiroAccount(account), isTrue);
    expect(isDegiroAccount(csv), isFalse);
    final entries = parseDegiroAccount(account);
    expect(cashTotal(entries, {CashKind.deposit}), 60000);
    expect(cashTotal(entries, {CashKind.dividend}, isin: 'X'), 800);
    expect(cashTotal(entries, {CashKind.tax}), -120);
    expect(cashTotal(entries, {CashKind.fee}), -250);
    expect(cashTotal(entries, {CashKind.balance}), 1250);

    final repository = FinanceRepository(AppDatabase(NativeDatabase.memory()));
    addTearDown(repository.close);
    await repository.addCash(entries);
    await repository.addCash(entries);
    expect(await repository.loadCash(), hasLength(entries.length));
  });

  test(
    'the investments settings are stored by key, the last value wins',
    () async {
      final repository = FinanceRepository(
        AppDatabase(NativeDatabase.memory()),
      );
      addTearDown(repository.close);
      expect(await repository.loadInvestmentSettings(), isEmpty);
      await repository.saveInvestmentSetting('investment-value-on', '0');
      await repository.saveInvestmentSetting('investment-value-on', '1');
      await repository.saveInvestmentSetting('investment-plan', '{}');
      expect(await repository.loadInvestmentSettings(), {
        'investment-value-on': '1',
        'investment-plan': '{}',
      });
    },
  );

  test('investments are stored once and prices kept', () async {
    final repository = FinanceRepository(AppDatabase(NativeDatabase.memory()));
    addTearDown(repository.close);
    final imported = parseDegiroTransactions(csv);
    await repository.addInvestments(imported.trades, imported.securities);
    await repository.saveSecurity(
      imported.securities.single.withSymbol('TST.DE'),
    );
    // A second import changes nothing, the ticker included.
    await repository.addInvestments(imported.trades, imported.securities);
    expect(await repository.loadTrades(), hasLength(4));
    final securities = await repository.loadSecurities();
    expect(securities['XX0000000001']!.symbol, 'TST.DE');

    final series = parseChart(chart('EUR', {DateTime(2026, 1, 5): 101.5}))!;
    await repository.savePrices('TST.DE', series);
    final cache = await repository.loadPrices();
    expect(cache.fetched, isNotNull);
    expect(cache.prices['TST.DE']!.points, series.points);
  });
}
