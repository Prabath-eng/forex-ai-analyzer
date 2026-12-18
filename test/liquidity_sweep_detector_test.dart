import 'package:flutter_test/flutter_test.dart';
import 'package:forex_ai_analyzer/services/liquidity_sweep_detector.dart';

void main() {
  const detector = LiquiditySweepDetector();

  List<Map<String, dynamic>> candles({
    double currentHigh = 105,
    double currentLow = 95,
    double currentClose = 100,
  }) {
    return [
      {'high': currentHigh, 'low': currentLow, 'close': currentClose},
      ...List.generate(
        9,
        (i) => {'high': 110.0 - i, 'low': 90.0 + i, 'close': 100.0},
      ),
    ];
  }

  test('Detects bullish liquidity sweep', () {
    final data = candles(currentLow: 88, currentClose: 95);
    expect(detector.sweepScore(data), 2);
  });

  test('Detects bearish liquidity sweep', () {
    final data = candles(currentHigh: 112, currentClose: 105);
    expect(detector.sweepScore(data), -2);
  });

  test('Returns zero when no liquidity sweep occurs', () {
    expect(detector.sweepScore(candles()), 0);
  });

  test('Returns zero when there are insufficient candles', () {
    expect(
      detector.sweepScore([
        {'high': 105, 'low': 95, 'close': 100},
      ]),
      0,
    );
  });

  test('Excludes current candle from liquidity reference levels', () {
    final data = candles(currentHigh: 150, currentLow: 50);
    final levels = detector.liquidityLevels(data);

    expect(levels['high'], 110);
    expect(levels['low'], 90);
  });
}
