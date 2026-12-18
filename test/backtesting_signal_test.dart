import 'package:flutter_test/flutter_test.dart';
import 'package:forex_ai_analyzer/backtesting_engine.dart';

void main() {
  test('bullish signal reaches take profit', () {
    final candles = [
      {
        'datetime': '2026-01-01T00:00',
        'open': 7.0,
        'high': 10.0,
        'low': 5.0,
        'close': 8.0,
      },
      {
        'datetime': '2026-01-01T00:15',
        'open': 8.0,
        'high': 9.0,
        'low': 4.0,
        'close': 5.0,
      },
      {
        'datetime': '2026-01-01T00:30',
        'open': 6.0,
        'high': 12.0,
        'low': 6.0,
        'close': 11.0,
      },
      {
        'datetime': '2026-01-01T00:45',
        'open': 11.0,
        'high': 11.0,
        'low': 5.0,
        'close': 6.0,
      },
      {
        'datetime': '2026-01-01T01:00',
        'open': 7.0,
        'high': 14.0,
        'low': 7.0,
        'close': 13.0,
      },
      {
        'datetime': '2026-01-01T01:15',
        'open': 13.0,
        'high': 13.0,
        'low': 6.0,
        'close': 7.0,
      },
      {
        'datetime': '2026-01-01T01:30',
        'open': 8.0,
        'high': 15.0,
        'low': 8.0,
        'close': 14.0,
      },
      {
        'datetime': '2026-01-01T01:45',
        'open': 13.0,
        'high': 14.0,
        'low': 7.0,
        'close': 13.0,
      },
      {
        'datetime': '2026-01-01T02:00',
        'open': 15.0,
        'high': 17.0,
        'low': 15.0,
        'close': 16.0,
      },
      {
        'datetime': '2026-01-01T02:15',
        'open': 15.5,
        'high': 18.0,
        'low': 3.5,
        'close': 16.5,
      },
      {
        'datetime': '2026-01-01T02:30',
        'open': 16.5,
        'high': 17.0,
        'low': 16.4,
        'close': 16.9,
      },
      {
        'datetime': '2026-01-01T02:45',
        'open': 16.5,
        'high': 17.0,
        'low': 16.4,
        'close': 16.9,
      },
    ];
    final engine = BacktestingEngine();
    final result = engine.run(asset: 'XAU/USD', candles: candles);
    expect(result.totalTrades, 1);
    expect(result.wins, 1);
    expect(result.losses, 0);
    expect(result.trades.first.result, 'WIN');

    final bearishCandles = candles.map((c) {
      final open = c["open"] as double;
      final high = c["high"] as double;
      final low = c["low"] as double;
      final close = c["close"] as double;
      return <String, dynamic>{
        "datetime": c["datetime"],
        "open": 25 - open,
        "high": 25 - low,
        "low": 25 - high,
        "close": 25 - close,
      };
    }).toList();
    final bearishResult = BacktestingEngine().run(
      asset: "XAU/USD",
      candles: bearishCandles,
    );
    expect(bearishResult.totalTrades, 1);
    expect(bearishResult.trades.first.direction, "SELL");
    final bearishWithCosts = BacktestingEngine().run(
      asset: "XAU/USD",
      candles: bearishCandles,
      spreadPrice: 0.2,
      slippagePrice: 0.05,
    );
    expect(bearishWithCosts.totalTrades, 1);
    expect(bearishWithCosts.trades.first.direction, "SELL");
    expect(
      bearishWithCosts.trades.first.entryPrice,
      closeTo(bearishResult.trades.first.entryPrice - 0.15, 0.000001),
    );
    expect(
      bearishWithCosts.netProfitPercent,
      lessThan(bearishResult.netProfitPercent),
    );

    final intradayGapCandles = candles
        .map((c) => Map<String, dynamic>.from(c))
        .toList();
    for (var i = 4; i < intradayGapCandles.length; i++) {
      final original = DateTime.parse(
        intradayGapCandles[i]["datetime"] as String,
      );
      intradayGapCandles[i]["datetime"] = original
          .add(const Duration(hours: 2))
          .toIso8601String();
    }
    final intradayGapResult = BacktestingEngine().run(
      asset: "XAU/USD",
      timeframe: "15m",
      candles: intradayGapCandles,
    );
    expect(intradayGapResult.totalTrades, 0);

    final dailyWeekendCandles = candles.asMap().entries.map((entry) {
      final i = entry.key;
      final copy = Map<String, dynamic>.from(entry.value);
      final day = i < 9 ? i : i + 2;
      copy["datetime"] = DateTime(
        2026,
        1,
        1,
      ).add(Duration(days: day)).toIso8601String();
      return copy;
    }).toList();
    final dailyWeekendResult = BacktestingEngine().run(
      asset: "XAU/USD",
      timeframe: "1D",
      candles: dailyWeekendCandles,
    );
    expect(dailyWeekendResult.totalTrades, 1);
    expect(dailyWeekendResult.wins, 1);
  });
}
