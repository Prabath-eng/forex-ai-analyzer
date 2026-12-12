import 'package:flutter_test/flutter_test.dart';
import 'package:forex_ai_analyzer/services/trade_outcome_tracker.dart';

class MemoryTradeStorage implements TradeStorage {
  final Map<String, String> data = {};

  @override
  Future<String?> read({required String key}) async => data[key];

  @override
  Future<void> write({required String key, required String value}) async {
    data[key] = value;
  }
}

void main() {
  late MemoryTradeStorage storage;
  late TradeOutcomeTracker tracker;

  setUp(() {
    storage = MemoryTradeStorage();
    tracker = TradeOutcomeTracker(storage: storage);
  });

  Future<void> recordBuy() async {
    await tracker.recordSignal(
      asset: 'XAU/USD',
      timeframe: '15m',
      direction: 'BUY',
      entryPrice: 5000,
      stopLoss: 4990,
      takeProfit: 5020,
      confidence: 75,
    );
    final trades = await tracker.loadTrades();
    trades.last['createdAt'] = DateTime.now()
        .toUtc()
        .subtract(const Duration(hours: 1))
        .toIso8601String();
    await tracker.saveTrades(trades);
  }

  Map<String, dynamic> candle(String datetime, double high, double low) {
    final middle = (high + low) / 2;
    return {
      'datetime': datetime,
      'open': middle,
      'high': high,
      'low': low,
      'close': middle,
    };
  }

  test('records a BUY signal as OPEN', () async {
    await recordBuy();
    final trades = await tracker.loadTrades();
    expect(trades, hasLength(1));
    expect(trades.first['direction'], 'BUY');
    expect(trades.first['status'], 'OPEN');
  });

  test('does not record repeated same-direction signal', () async {
    await recordBuy();
    await recordBuy();

    expect(await tracker.loadTrades(), hasLength(1));
  });

  test('marks BUY trade WIN when take profit is reached', () async {
    await recordBuy();
    final trade = (await tracker.loadTrades()).first;
    final entryTime = DateTime.parse(trade['createdAt'] as String);
    final nextTime = entryTime.add(const Duration(minutes: 15));

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '15m',
      candles: [candle(nextTime.toIso8601String(), 5021, 5001)],
    );

    expect(trades.first['status'], 'WIN');
    expect(trades.first['exitPrice'], 5020);
  });

  test('marks BUY trade LOSS when stop loss is reached', () async {
    await recordBuy();
    final trade = (await tracker.loadTrades()).first;
    final nextTime = DateTime.parse(trade['createdAt'] as String)
        .add(const Duration(minutes: 15));

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '15m',
      candles: [candle(nextTime.toIso8601String(), 5001, 4989)],
    );

    expect(trades.first['status'], 'LOSS');
    expect(trades.first['exitPrice'], 4990);
  });

  test('marks REVIEW when TP and SL are touched in same candle', () async {
    await recordBuy();
    final trade = (await tracker.loadTrades()).first;
    final nextTime = DateTime.parse(trade['createdAt'] as String)
        .add(const Duration(minutes: 15));

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '15m',
      candles: [candle(nextTime.toIso8601String(), 5021, 4989)],
    );

    expect(trades.first['status'], 'REVIEW');
    expect(trades.first['exitPrice'], isNull);
  });

  test('ignores a candle that has not closed yet', () async {
    await recordBuy();
    final recentCandleTime = DateTime.now().toUtc().subtract(
      const Duration(minutes: 5),
    );

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '15m',
      candles: [candle(recentCandleTime.toIso8601String(), 5021, 4989)],
    );

    expect(trades.first['status'], 'OPEN');
  });

  test('does not auto-classify daily timeframe trades', () async {
    await tracker.recordSignal(
      asset: 'XAU/USD',
      timeframe: '1D',
      direction: 'BUY',
      entryPrice: 5000,
      stopLoss: 4990,
      takeProfit: 5020,
      confidence: 75,
    );

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '1D',
      candles: [
        candle(
          DateTime.now()
              .toUtc()
              .subtract(const Duration(days: 2))
              .toIso8601String(),
          5021,
          4989,
        ),
      ],
    );

    expect(trades.single['status'], 'OPEN');
  });

  test('does not evaluate a trade against another asset', () async {
    await recordBuy();
    final trade = (await tracker.loadTrades()).first;
    final nextTime = DateTime.parse(trade['createdAt'] as String)
        .add(const Duration(minutes: 15));

    final trades = await tracker.updateOpenTrades(
      asset: 'EUR/USD',
      timeframe: '15m',
      candles: [candle(nextTime.toIso8601String(), 5021, 4989)],
    );

    expect(trades.first['status'], 'OPEN');
  });

  test('does not evaluate a trade against another timeframe', () async {
    await recordBuy();
    final trade = (await tracker.loadTrades()).first;
    final nextTime = DateTime.parse(trade['createdAt'] as String)
        .add(const Duration(minutes: 15));

    final trades = await tracker.updateOpenTrades(
      asset: 'XAU/USD',
      timeframe: '1H',
      candles: [candle(nextTime.toIso8601String(), 5021, 4989)],
    );

    expect(trades.first['status'], 'OPEN');
  });

  test(
    'records a new opposite signal while the previous trade is OPEN',
    () async {
      await recordBuy();

      await tracker.recordSignal(
        asset: 'XAU/USD',
        timeframe: '15m',
        direction: 'SELL',
        entryPrice: 5000,
        stopLoss: 5010,
        takeProfit: 4980,
        confidence: 75,
      );

      final trades = await tracker.loadTrades();
      expect(trades, hasLength(2));
      expect(trades[0]['status'], 'OPEN');
      expect(trades[0]['direction'], 'BUY');
      expect(trades[1]['status'], 'OPEN');
      expect(trades[1]['direction'], 'SELL');
    },
  );

  test('NEUTRAL resets direction so a later BUY can be recorded', () async {
    await recordBuy();

    await tracker.recordSignal(
      asset: 'XAU/USD',
      timeframe: '15m',
      direction: 'NEUTRAL',
      entryPrice: 0,
      stopLoss: 0,
      takeProfit: 0,
      confidence: 50,
    );

    await recordBuy();
    expect(await tracker.loadTrades(), hasLength(2));
  });
}
