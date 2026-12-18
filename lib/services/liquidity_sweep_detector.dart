import 'dart:math' as math;

class LiquiditySweepDetector {
  const LiquiditySweepDetector();

  Map<String, double> liquidityLevels(
    List<Map<String, dynamic>> candlesNewestFirst,
  ) {
    if (candlesNewestFirst.length < 10) {
      return {'high': 0, 'low': 0};
    }

    final referenceCandles = candlesNewestFirst.skip(1).take(30);

    final highs = <double>[];
    final lows = <double>[];

    for (final candle in referenceCandles) {
      final high = double.tryParse(candle['high']?.toString() ?? '');
      final low = double.tryParse(candle['low']?.toString() ?? '');

      if (high != null && high.isFinite && high > 0) highs.add(high);
      if (low != null && low.isFinite && low > 0) lows.add(low);
    }

    if (highs.isEmpty || lows.isEmpty) {
      return {'high': 0, 'low': 0};
    }

    return {'high': highs.reduce(math.max), 'low': lows.reduce(math.min)};
  }

  int sweepScore(List<Map<String, dynamic>> candlesNewestFirst) {
    if (candlesNewestFirst.length < 10) return 0;

    final levels = liquidityLevels(candlesNewestFirst);
    final current = candlesNewestFirst.first;

    final high = double.tryParse(current['high']?.toString() ?? '');
    final low = double.tryParse(current['low']?.toString() ?? '');
    final close = double.tryParse(current['close']?.toString() ?? '');

    if (high == null ||
        low == null ||
        close == null ||
        !high.isFinite ||
        !low.isFinite ||
        !close.isFinite ||
        high < low) {
      return 0;
    }

    var score = 0;

    if (levels['high']! > 0 &&
        high > levels['high']! &&
        close < levels['high']!) {
      score -= 2;
    }

    if (levels['low']! > 0 && low < levels['low']! && close > levels['low']!) {
      score += 2;
    }

    return score;
  }
}
