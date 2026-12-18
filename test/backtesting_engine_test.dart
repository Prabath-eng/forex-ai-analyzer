import 'package:flutter_test/flutter_test.dart';

import 'package:forex_ai_analyzer/backtesting_engine.dart';

void main() {
  test('drawdown metrics have safe defaults', () {
    const result = BacktestResult(
      totalTrades: 0,
      wins: 0,
      losses: 0,
      winRate: 0,
      netProfitPercent: 0,
      maxDrawdownPercent: 0,
      trades: [],
    );

    expect(result.peakEquityPercent, 0);
    expect(result.currentDrawdownPercent, 0);
    expect(result.drawdownRecovered, true);
  });

  test('empty candles returns zero trades', () {
    final engine = BacktestingEngine();
    final result = engine.run(asset: 'XAU/USD', candles: []);
    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
  });
  test('insufficient candles return zero trades', () {
    final result = BacktestingEngine().run(
      asset: 'XAU/USD',
      candles: List.generate(
        5,
        (i) => {
          'datetime': '2026-01-01T00:0$i:00',
          'open': 100.0,
          'high': 101.0,
          'low': 99.0,
          'close': 100.0,
        },
      ),
    );
    expect(result.totalTrades, 0);
  });

  test('invalid OHLC candle rejects the backtest safely', () {
    final candles = List.generate(
      11,
      (i) => {
        'datetime': '2026-01-01T00:${i.toString().padLeft(2, '0')}:00',
        'open': 100.0,
        'high': 101.0,
        'low': 99.0,
        'close': 100.0,
      },
    );

    candles[5]['high'] = 98.0;

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: candles);

    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
  });

  test('duplicate timestamps reject the backtest safely', () {
    final candles = List.generate(
      11,
      (i) => {
        'datetime': '2026-01-01T00:${i.toString().padLeft(2, '0')}:00',
        'open': 100.0,
        'high': 101.0,
        'low': 99.0,
        'close': 100.0,
      },
    );
    candles[5]['datetime'] = candles[4]['datetime'] as String;

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: candles);

    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
  });

  test('parser treats timezone-less timestamps as UTC', () {
    final parsed = BacktestingEngine().parseTimestamp('2026-01-01 00:04:00');
    expect(parsed, DateTime.utc(2026, 1, 1, 0, 4));
    expect(parsed!.isUtc, isTrue);
  });

  test('parser converts explicit UTC and +03:00 offsets correctly', () {
    final engine = BacktestingEngine();
    final utc = engine.parseTimestamp('2026-01-01T00:04:00Z');
    final offset = engine.parseTimestamp('2026-01-01T03:04:00+03:00');
    expect(utc, DateTime.utc(2026, 1, 1, 0, 4));
    expect(offset, DateTime.utc(2026, 1, 1, 0, 4));
    expect(utc!.isUtc, isTrue);
    expect(offset!.isUtc, isTrue);
  });

  test('parser rejects malformed timestamps', () {
    expect(BacktestingEngine().parseTimestamp('not-a-date'), isNull);
  });

  test('timezone-less timestamps are treated as UTC', () {
    final candles = List.generate(
      11,
      (i) => {
        'datetime': '2026-01-01T00:${i.toString().padLeft(2, '0')}:00',
        'open': 100.0,
        'high': 101.0,
        'low': 99.0,
        'close': 100.0,
      },
    );
    candles[5]['datetime'] = '2026-01-01T00:04:00Z';

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: candles);

    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
  });

  test('malformed timestamps reject the backtest safely', () {
    final candles = List.generate(
      11,
      (i) => {
        'datetime': '2026-01-01T00:${i.toString().padLeft(2, '0')}:00',
        'open': 100.0,
        'high': 101.0,
        'low': 99.0,
        'close': 100.0,
      },
    );
    candles[5]['datetime'] = 'not-a-valid-date';

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: candles);

    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
  });

  test('BacktestTrade defaults to percentage fallback', () {
    final trade = BacktestTrade(
      direction: 'BUY',
      signalTime: '2026-01-01T00:00:00',
      entryTime: '2026-01-01T00:15:00',
      entryPrice: 100.0,
      stopLoss: 99.0,
      takeProfit: 102.0,
    );

    expect(trade.riskCalculationMethod, 'PERCENTAGE FALLBACK');
  });

  test('BacktestTrade records ATR-based risk method', () {
    final trade = BacktestTrade(
      direction: 'BUY',
      signalTime: '2026-01-01T00:00:00',
      entryTime: '2026-01-01T00:15:00',
      entryPrice: 100.0,
      stopLoss: 98.0,
      takeProfit: 104.0,
      riskCalculationMethod: 'ATR-BASED',
    );

    expect(trade.riskCalculationMethod, 'ATR-BASED');
  });

  test('BUY trade hits stop loss after a downward gap', () {
    final candles = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [16.4, 16.2, 16.2, 16.2],
      [15.8, 15.5, 15.6, 15.6],
    ];

    final history = List.generate(candles.length, (i) {
      final bar = candles[i];
      return {
        'datetime':
            '2026-01-01T${(i * 15 ~/ 60).toString().padLeft(2, '0')}:${(i * 15 % 60).toString().padLeft(2, '0')}:00',
        'open': bar[3],
        'high': bar[0],
        'low': bar[1],
        'close': bar[2],
      };
    });

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: history);

    expect(result.totalTrades, 1);
    expect(result.wins, 0);
    expect(result.losses, 1);
    expect(result.trades.first.direction, 'BUY');
    expect(result.trades.first.result, 'LOSS');
    expect(result.trades.first.exitPrice, closeTo(15.6, 0.000001));
    expect(result.trades.first.riskCalculationMethod, 'PERCENTAGE FALLBACK');
    expect(result.trades.first.exitPrice, closeTo(15.6, 0.000001));
  });

  test('BUY take-profit opening gap wins even if candle later touches stop loss', () {
    final candles = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [16.4, 16.2, 16.2, 16.2],
      [16.8, 15.5, 15.6, 16.6],
    ];

    final history = List.generate(candles.length, (i) {
      final bar = candles[i];
      return {
        'datetime':
            '2026-01-01T${(i * 15 ~/ 60).toString().padLeft(2, '0')}:${(i * 15 % 60).toString().padLeft(2, '0')}:00',
        'open': bar[3],
        'high': bar[0],
        'low': bar[1],
        'close': bar[2],
      };
    });

    final result = BacktestingEngine().run(asset: 'XAU/USD', candles: history);

    expect(result.totalTrades, 1);
    expect(result.wins, 1);
    expect(result.losses, 0);
    expect(result.trades.first.direction, 'BUY');
    expect(result.trades.first.result, 'WIN');
    expect(result.trades.first.exitPrice, closeTo(16.6, 0.000001));
    expect(result.trades.first.riskCalculationMethod, 'PERCENTAGE FALLBACK');
    expect(result.trades.first.exitPrice, closeTo(16.6, 0.000001));
  });

  test('date filter keeps earlier candles for warm-up', () {
    final values = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [17.0, 16.1, 16.8, 16.2],
    ];
    final history = List.generate(values.length, (i) {
      final b = values[i];
      final timestamp = DateTime(
        2026,
        1,
        1,
        21,
        45,
      ).add(Duration(minutes: i * 15));
      return {
        'datetime': timestamp.toIso8601String(),
        'open': b[3],
        'high': b[0],
        'low': b[1],
        'close': b[2],
      };
    });

    final result = BacktestingEngine().run(
      asset: 'XAU/USD',
      candles: history,
      startDate: DateTime(2026, 1, 2),
    );
    expect(result.totalTrades, 1);
    expect(result.wins, 1);
  });

  test('date filter excludes signals after start range', () {
    final history = List.generate(
      11,
      (i) => {
        'datetime': '2026-01-01T00:${i.toString().padLeft(2, '0')}:00',
        'open': 100.0,
        'high': 101.0,
        'low': 99.0,
        'close': 100.0,
      },
    );
    final result = BacktestingEngine().run(
      asset: 'XAU/USD',
      candles: history,
      startDate: DateTime(2026, 1, 2),
    );
    expect(result.totalTrades, 0);
  });
  test("entry gap prevents opening a trade", () {
    final bars = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [16.4, 16.2, 16.2, 16.2],
      [15.8, 15.5, 15.6, 15.6],
    ];
    final candles = List.generate(bars.length, (i) {
      final time = DateTime.utc(
        2026,
        1,
        1,
      ).add(Duration(minutes: i * 15 + (i >= 10 ? 120 : 0)));
      return {
        "datetime": time.toIso8601String(),
        "open": bars[i][3],
        "high": bars[i][0],
        "low": bars[i][1],
        "close": bars[i][2],
      };
    });
    final result = BacktestingEngine().run(asset: "XAU/USD", candles: candles);
    expect(result.totalTrades, 0);
    expect(result.trades, isEmpty);
  });

  test("exit gap marks an open trade for review", () {
    final bars = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [16.4, 16.2, 16.2, 16.2],
      [15.8, 15.5, 15.6, 15.6],
    ];
    final candles = List.generate(bars.length, (i) {
      final time = DateTime.utc(
        2026,
        1,
        1,
      ).add(Duration(minutes: i * 15 + (i >= 11 ? 105 : 0)));
      return {
        "datetime": time.toIso8601String(),
        "open": bars[i][3],
        "high": bars[i][0],
        "low": bars[i][1],
        "close": bars[i][2],
      };
    });
    final result = BacktestingEngine().run(asset: "XAU/USD", candles: candles);
    expect(result.trades, hasLength(1));
    expect(result.trades.first.result, "REVIEW");
    expect(result.trades.first.exitPrice, isNull);
    expect(result.trades.first.profitPercent, isNull);
    expect(result.totalTrades, 0);
    expect(result.wins, 0);
    expect(result.losses, 0);
    expect(result.netProfitPercent, 0);
  });

  test("BUY spread and slippage reduce net profit", () {
    final bars = [
      [10.0, 5.0, 8.0, 8.0],
      [9.0, 4.0, 5.0, 5.0],
      [12.0, 6.0, 11.0, 11.0],
      [11.0, 5.0, 6.0, 6.0],
      [14.0, 7.0, 13.0, 13.0],
      [13.0, 6.0, 7.0, 7.0],
      [15.0, 8.0, 14.0, 14.0],
      [14.0, 7.0, 13.0, 13.0],
      [18.0, 15.5, 16.0, 16.0],
      [17.0, 14.5, 16.2, 15.8],
      [16.4, 16.2, 16.2, 16.2],
      [15.8, 15.5, 15.6, 15.6],
    ];
    final candles = List.generate(bars.length, (i) {
      final bar = bars[i];
      return {
        "datetime": DateTime.utc(
          2026,
          1,
          1,
        ).add(Duration(minutes: i * 15)).toIso8601String(),
        "open": bar[3],
        "high": bar[0],
        "low": bar[1],
        "close": bar[2],
      };
    });

    final baseline = BacktestingEngine().run(
      asset: "XAU/USD",
      candles: candles,
    );
    final withCosts = BacktestingEngine().run(
      asset: "XAU/USD",
      candles: candles,
      spreadPrice: 0.2,
      slippagePrice: 0.05,
    );

    expect(baseline.trades, hasLength(1));
    expect(withCosts.trades, hasLength(1));
    expect(withCosts.trades.first.direction, "BUY");
    expect(withCosts.trades.first.result, "LOSS");
    expect(
      withCosts.trades.first.entryPrice,
      closeTo(baseline.trades.first.entryPrice + 0.15, 0.000001),
    );
    expect(withCosts.netProfitPercent, lessThan(baseline.netProfitPercent));
  });

  test("negative spread is rejected", () {
    expect(
      () => BacktestingEngine().run(
        asset: "XAU/USD",
        candles: [],
        spreadPrice: -0.1,
      ),
      throwsArgumentError,
    );
  });

  test("negative slippage is rejected", () {
    expect(
      () => BacktestingEngine().run(
        asset: "XAU/USD",
        candles: [],
        slippagePrice: -0.1,
      ),
      throwsArgumentError,
    );
  });

  test("NaN slippage is rejected", () {
    expect(
      () => BacktestingEngine().run(
        asset: "XAU/USD",
        candles: [],
        slippagePrice: double.nan,
      ),
      throwsArgumentError,
    );
  });

  test("infinite spread is rejected", () {
    expect(
      () => BacktestingEngine().run(
        asset: "XAU/USD",
        candles: [],
        spreadPrice: double.infinity,
      ),
      throwsArgumentError,
    );
  });
}
