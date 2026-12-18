import 'atr_calculator.dart';
import 'fvg_detector.dart';
import 'order_block_detector.dart';
import 'stateful_market_structure.dart';

class BacktestTrade {
  final String direction;
  final String signalTime;
  final String entryTime;
  final double entryPrice;
  final double stopLoss;
  final double takeProfit;
  final String? exitTime;
  final double? exitPrice;
  final String? result;
  final double? profitPercent;
  final String riskCalculationMethod;

  const BacktestTrade({
    required this.direction,
    required this.signalTime,
    required this.entryTime,
    required this.entryPrice,
    required this.stopLoss,
    required this.takeProfit,
    this.exitTime,
    this.exitPrice,
    this.result,
    this.profitPercent,
    this.riskCalculationMethod = 'PERCENTAGE FALLBACK',
  });
}

class BacktestResult {
  final int totalTrades;
  final int wins;
  final int losses;
  final double winRate;
  final double netProfitPercent;
  final double maxDrawdownPercent;
  final double peakEquityPercent;
  final double currentDrawdownPercent;
  final bool drawdownRecovered;
  final List<BacktestTrade> trades;
  final double profitFactor;
  final double averageWinPercent;
  final double averageLossPercent;
  final int maxConsecutiveWins;
  final int maxConsecutiveLosses;
  final List<double> equityCurvePercent;

  const BacktestResult({
    required this.totalTrades,
    required this.wins,
    required this.losses,
    required this.winRate,
    required this.netProfitPercent,
    required this.maxDrawdownPercent,
    required this.trades,
    this.peakEquityPercent = 0,
    this.currentDrawdownPercent = 0,
    this.drawdownRecovered = true,
    this.profitFactor = 0,
    this.averageWinPercent = 0,
    this.averageLossPercent = 0,
    this.maxConsecutiveWins = 0,
    this.maxConsecutiveLosses = 0,
    this.equityCurvePercent = const [],
  });
}

class BacktestingEngine {
  final double stopLossPercent;
  final double takeProfitPercent;

  BacktestingEngine({this.stopLossPercent = 1.0, this.takeProfitPercent = 2.0})
    : assert(stopLossPercent > 0),
      assert(takeProfitPercent > 0);

  final StatefulMarketStructure _structure = StatefulMarketStructure();
  final AtrCalculator _atrCalculator = const AtrCalculator();

  void reset() {
    _structure.reset();
  }

  bool _isValidCandle(Map<String, dynamic> candle) {
    final open = double.tryParse(candle['open']?.toString() ?? '');
    final high = double.tryParse(candle['high']?.toString() ?? '');
    final low = double.tryParse(candle['low']?.toString() ?? '');
    final close = double.tryParse(candle['close']?.toString() ?? '');

    if ([
      open,
      high,
      low,
      close,
    ].any((value) => value == null || !value.isFinite || value <= 0)) {
      return false;
    }

    return high! >= open! &&
        high >= close! &&
        low! <= open &&
        low <= close &&
        high >= low;
  }

  DateTime? parseTimestamp(String raw) {
    final normalized = raw.replaceFirst(" ", "T");
    final hasTimezone = RegExp(r"(?:[zZ]|[+-]\d{2}:?\d{2})$")
        .hasMatch(normalized);
    return DateTime.tryParse(hasTimezone ? normalized : "${normalized}Z");
  }

  bool _hasValidTimestamps(List<Map<String, dynamic>> candles) {
    final seenTimestamps = <int>{};

    for (final candle in candles) {
      final rawDatetime = candle["datetime"];
      if (rawDatetime is! String) return false;

      final parsed = parseTimestamp(rawDatetime);
      if (parsed == null) return false;

      final timestamp = parsed.toUtc().microsecondsSinceEpoch;
      if (!seenTimestamps.add(timestamp)) return false;
    }

    return true;
  }

  Duration _maximumCandleGap(String timeframe) {
    const intervals = <String, Duration>{
      "1m": Duration(minutes: 1),
      "5m": Duration(minutes: 5),
      "15m": Duration(minutes: 15),
      "30m": Duration(minutes: 30),
      "1H": Duration(hours: 1),
      "4H": Duration(hours: 4),
      "1D": Duration(days: 1),
    };
    final interval = intervals[timeframe] ?? intervals["15m"]!;
    if (timeframe == "1D") return const Duration(days: 4);
    return Duration(microseconds: interval.inMicroseconds * 3 ~/ 2);
  }

  double _number(Map<String, dynamic> candle, String key) {
    return double.tryParse(candle[key]?.toString() ?? '') ?? 0;
  }

  String _marketTrend(List<Map<String, dynamic>> candles) {
    if (candles.length < 5) return 'WAITING';

    final recent = candles.take(20).toList();
    final closes = recent
        .map((c) => _number(c, 'close'))
        .where((v) => v > 0)
        .toList();

    if (closes.length < 5) return 'WAITING';

    final oldest = closes.last;
    final newest = closes.first;
    final change = ((newest - oldest) / oldest) * 100;

    if (change >= 0.15) return 'UPTREND';
    if (change <= -0.15) return 'DOWNTREND';
    return 'SIDEWAYS';
  }

  int _candlestickScore(List<Map<String, dynamic>> candles) {
    if (candles.length < 2) return 0;

    final current = candles[0];
    final previous = candles[1];

    final open = _number(current, 'open');
    final high = _number(current, 'high');
    final low = _number(current, 'low');
    final close = _number(current, 'close');
    final prevOpen = _number(previous, 'open');
    final prevClose = _number(previous, 'close');

    final body = (close - open).abs();
    final upperWick = high - (open > close ? open : close);
    final lowerWick = (open < close ? open : close) - low;

    int score = 0;

    if (lowerWick > body * 2) score += 2;
    if (upperWick > body * 2) score -= 2;

    if (close > open &&
        prevClose < prevOpen &&
        close > prevOpen &&
        open < prevClose) {
      score += 2;
    }

    if (close < open &&
        prevClose > prevOpen &&
        close < prevOpen &&
        open > prevClose) {
      score -= 2;
    }

    return score.clamp(-2, 2);
  }

  Map<String, double> _liquidityLevels(List<Map<String, dynamic>> candles) {
    if (candles.length < 10) return {'high': 0, 'low': 0};

    final recent = candles.skip(1).take(30).toList();
    final highs = recent.map((c) => _number(c, 'high')).where((v) => v > 0);
    final lows = recent.map((c) => _number(c, 'low')).where((v) => v > 0);

    if (highs.isEmpty || lows.isEmpty) return {'high': 0, 'low': 0};

    return {
      'high': highs.reduce((a, b) => a > b ? a : b),
      'low': lows.reduce((a, b) => a < b ? a : b),
    };
  }

  int _liquiditySweepScore(List<Map<String, dynamic>> candles) {
    if (candles.length < 10) return 0;

    final levels = _liquidityLevels(candles);
    final current = candles.first;
    final high = _number(current, 'high');
    final low = _number(current, 'low');
    final close = _number(current, 'close');

    if (high > levels['high']! && close < levels['high']!) return -2;
    if (low < levels['low']! && close > levels['low']!) return 2;

    return 0;
  }

  Map<String, double> _supportResistance(List<Map<String, dynamic>> candles) {
    if (candles.length < 10) {
      return {'support': 0, 'resistance': 0};
    }

    final recent = candles.take(20).toList();
    final lows = recent.map((c) => _number(c, 'low')).where((v) => v > 0);
    final highs = recent.map((c) => _number(c, 'high')).where((v) => v > 0);

    if (lows.isEmpty || highs.isEmpty) {
      return {'support': 0, 'resistance': 0};
    }

    return {
      'support': lows.reduce((a, b) => a < b ? a : b),
      'resistance': highs.reduce((a, b) => a > b ? a : b),
    };
  }

  int _momentumScore(List<Map<String, dynamic>> candles) {
    final closes = candles
        .map((c) => _number(c, 'close'))
        .where((v) => v > 0)
        .take(20)
        .toList();

    if (closes.length < 10) return 0;

    final recent = closes.take(5).reduce((a, b) => a + b) / 5;
    final older = closes.skip(5).take(5).reduce((a, b) => a + b) / 5;

    if (recent > older) return 1;
    if (recent < older) return -1;
    return 0;
  }

  int _liquidityLevelScore(List<Map<String, dynamic>> candles) {
    if (candles.isEmpty) return 0;
    final levels = _liquidityLevels(candles);
    final price = _number(candles.first, 'close');
    var score = 0;
    if (levels['low']! > 0 && price > 0 && price <= levels['low']! * 1.001) {
      score++;
    }
    if (levels['high']! > 0 && price > 0 && price >= levels['high']! * 0.999) {
      score--;
    }
    return score;
  }

  String _signalForCandles(List<Map<String, dynamic>> candles, String asset) {
    if (candles.length < 10) return 'NEUTRAL';
    final trend = _marketTrend(candles);
    final structure = _structure.update(asset: asset, candles: candles);
    if (structure.choch) return 'NEUTRAL';
    final liquidityScore = _liquidityLevelScore(candles);
    final sweepScore = _liquiditySweepScore(candles);
    final candleScore = _candlestickScore(candles);
    final momentumScore = _momentumScore(candles);
    final levels = _supportResistance(candles);
    final price = _number(candles.first, 'close');
    var srScore = 0;
    if (levels['support']! > 0 && price <= levels['support']! * 1.002) {
      srScore = 1;
    } else if (levels['resistance']! > 0 &&
        price >= levels['resistance']! * 0.998) {
      srScore = -1;
    }
    var fvgScore = 0;
    if (price > 0) {
      for (final gap in detectFairValueGaps(candles)) {
        if (!gap.filled && price >= gap.bottom && price <= gap.top) {
          fvgScore = gap.direction == 'BULLISH' ? 1 : -1;
          break;
        }
      }
    }

    var orderBlockScore = 0;
    if (price > 0) {
      for (final block in detectOrderBlocks(candles)) {
        if (block.confirmed &&
            !block.filled &&
            !block.invalidated &&
            price >= block.bottom &&
            price <= block.top) {
          orderBlockScore = block.direction == 'BULLISH' ? 1 : -1;
          break;
        }
      }
    }

    final trendScore = trend == 'UPTREND'
        ? 2
        : trend == 'DOWNTREND'
        ? -2
        : 0;
    final total =
        liquidityScore +
        sweepScore +
        candleScore +
        momentumScore +
        srScore +
        trendScore +
        fvgScore +
        orderBlockScore;
    if (trend == 'UPTREND' && structure.trend == 'BULLISH' && total >= 3) {
      return 'BUY';
    }
    if (trend == 'DOWNTREND' && structure.trend == 'BEARISH' && total <= -3) {
      return 'SELL';
    }
    return 'NEUTRAL';
  }

  BacktestResult run({
    required String asset,
    required List<Map<String, dynamic>> candles,
    String timeframe = '15m',
    DateTime? startDate,
    DateTime? endDate,
    double spreadPrice = 0,
    double slippagePrice = 0,
  }) {
    if (spreadPrice.isFinite == false ||
        spreadPrice < 0 ||
        slippagePrice.isFinite == false ||
        slippagePrice < 0) {
      throw ArgumentError(
        "Spread and slippage must be finite, non-negative values",
      );
    }
    reset();
    final history = List<Map<String, dynamic>>.from(candles);
    if (!_hasValidTimestamps(history) ||
        history.any((candle) => !_isValidCandle(candle))) {
      return BacktestResult(
        totalTrades: 0,
        wins: 0,
        losses: 0,
        winRate: 0,
        netProfitPercent: 0,
        maxDrawdownPercent: 0,
        trades: [],
      );
    }
    history.sort(
      (a, b) =>
          parseTimestamp(a["datetime"] as String)!
              .compareTo(parseTimestamp(b["datetime"] as String)!),
    );
    final trades = <BacktestTrade>[];
    var wins = 0;
    var losses = 0;
    var equity = 0.0;
    var peak = 0.0;
    var maxDrawdown = 0.0;
    var grossProfit = 0.0;
    var grossLoss = 0.0;
    var currentWinStreak = 0;
    var currentLossStreak = 0;
    var maxWinStreak = 0;
    var maxLossStreak = 0;
    final equityCurve = <double>[0.0];
    var nextAvailableIndex = 9;
    if (history.length < 11) {
      return BacktestResult(
        totalTrades: 0,
        wins: 0,
        losses: 0,
        winRate: 0,
        netProfitPercent: 0,
        maxDrawdownPercent: 0,
        trades: [],
      );
    }
    final startKey = startDate?.toIso8601String().substring(0, 10);
    final endKey = endDate?.toIso8601String().substring(0, 10);

    var segmentStartIndex = 0;
    final maximumGap = _maximumCandleGap(timeframe);

    for (var i = 1; i < history.length - 1; i++) {
      final previousTime = parseTimestamp(
        history[i - 1]["datetime"] as String,
      )!;
      final currentTime = parseTimestamp(history[i]["datetime"] as String)!;

      if (currentTime.difference(previousTime) > maximumGap) {
        segmentStartIndex = i;
        _structure.reset();
      }

      if (i < nextAvailableIndex) continue;
      if (i - segmentStartIndex + 1 < 10) continue;

      final signalTime = (history[i]['datetime'] ?? '').toString();
      final signalDay = signalTime.length >= 10
          ? signalTime.substring(0, 10)
          : '';
      if ((startKey != null || endKey != null) && signalDay.isEmpty) continue;
      if (startKey != null && signalDay.compareTo(startKey) < 0) continue;
      if (endKey != null && signalDay.compareTo(endKey) > 0) continue;

      final available = history
          .sublist(segmentStartIndex, i + 1)
          .reversed
          .toList();
      final signal = _signalForCandles(available, asset);
      if (signal != 'BUY' && signal != 'SELL') continue;
      final entry = history[i + 1];
      final entryDateTime = parseTimestamp(entry['datetime'] as String)!;
      if (entryDateTime.difference(currentTime) > maximumGap) continue;
      final entryTime = (entry['datetime'] ?? '').toString();
      final entryDay = entryTime.length >= 10 ? entryTime.substring(0, 10) : '';
      if (endKey != null &&
          (entryDay.isEmpty || entryDay.compareTo(endKey) > 0)) {
        continue;
      }

      final midEntryPrice = _number(entry, 'open');
      if (midEntryPrice <= 0) continue;
      final isBuy = signal == 'BUY';
      final spreadHalf = spreadPrice / 2;
      final executionCost = spreadHalf + slippagePrice;
      final entryPrice =
          midEntryPrice + (isBuy ? executionCost : -executionCost);
      final atr = _atrCalculator.calculate(available);
      final atrRisk = atr == null
          ? null
          : _atrCalculator.calculateRisk(
              direction: signal,
              entryPrice: midEntryPrice,
              atr: atr,
            );
      final sl =
          atrRisk?['stopLoss'] ??
          midEntryPrice * (1 + (isBuy ? -1 : 1) * stopLossPercent / 100);
      final tp =
          atrRisk?['takeProfit'] ??
          midEntryPrice * (1 + (isBuy ? 1 : -1) * takeProfitPercent / 100);
      var exitTime = '';
      var exitPrice = 0.0;
      var result = 'OPEN';
      var exitIndex = -1;
      for (var j = i + 1; j < history.length; j++) {
        final bar = history[j];
        final barTime = (bar['datetime'] ?? '').toString();
        final barDay = barTime.length >= 10 ? barTime.substring(0, 10) : '';
        if (endKey != null &&
            (barDay.isEmpty || barDay.compareTo(endKey) > 0)) {
          break;
        }

        final previousBarTime = parseTimestamp(
          history[j - 1]['datetime'] as String,
        )!;
        final currentBarTime = parseTimestamp(bar['datetime'] as String)!;
        if (currentBarTime.difference(previousBarTime) > maximumGap) {
          result = 'REVIEW';
          exitTime = barTime;
          exitIndex = j;
          break;
        }

        final open = _number(bar, 'open');
        final high = _number(bar, 'high');
        final low = _number(bar, 'low');
        final sideOffset = isBuy ? -spreadHalf : spreadHalf;
        final sideOpen = open + sideOffset;
        final sideHigh = high + sideOffset;
        final sideLow = low + sideOffset;
        final stopLossGap = isBuy ? sideOpen <= sl : sideOpen >= sl;
        final takeProfitGap = isBuy ? sideOpen >= tp : sideOpen <= tp;
        if (stopLossGap || takeProfitGap) {
          result = stopLossGap ? 'LOSS' : 'WIN';
          exitPrice = sideOpen + (isBuy ? -slippagePrice : slippagePrice);
          exitTime = barTime;
          exitIndex = j;
          break;
        } else if (isBuy ? sideLow <= sl : sideHigh >= sl) {
          result = 'LOSS';
          exitPrice = sl + (isBuy ? -slippagePrice : slippagePrice);
          exitTime = barTime;
          exitIndex = j;
          break;
        } else if (isBuy ? sideHigh >= tp : sideLow <= tp) {
          result = 'WIN';
          exitPrice = tp + (isBuy ? -slippagePrice : slippagePrice);
          exitTime = barTime;
          exitIndex = j;
          break;
        }
      }
      if (result == 'OPEN') continue;
      nextAvailableIndex = exitIndex + 1;
      final profit =
          ((exitPrice - entryPrice) / entryPrice) * 100 * (isBuy ? 1 : -1);
      if (result != "REVIEW") {
        result = profit > 0 ? "WIN" : "LOSS";
      }
      trades.add(
        BacktestTrade(
          direction: signal,
          signalTime: (history[i]['datetime'] ?? '').toString(),
          entryTime: (entry['datetime'] ?? '').toString(),
          entryPrice: entryPrice,
          stopLoss: sl,
          takeProfit: tp,
          exitTime: exitTime,
          exitPrice: result == 'REVIEW' ? null : exitPrice,
          result: result,
          profitPercent: result == 'REVIEW' ? null : profit,
          riskCalculationMethod: atrRisk != null
              ? 'ATR-BASED'
              : 'PERCENTAGE FALLBACK',
        ),
      );
      if (result == 'REVIEW') continue;
      if (result == 'WIN') {
        wins++;
        grossProfit += profit;
        currentWinStreak++;
        currentLossStreak = 0;
        if (currentWinStreak > maxWinStreak) maxWinStreak = currentWinStreak;
      } else {
        losses++;
        grossLoss += profit.abs();
        currentLossStreak++;
        currentWinStreak = 0;
        if (currentLossStreak > maxLossStreak) {
          maxLossStreak = currentLossStreak;
        }
      }
      equity += profit;
      equityCurve.add(equity);
      if (equity > peak) peak = equity;
      final drawdown = peak - equity;
      if (drawdown > maxDrawdown) maxDrawdown = drawdown;
    }
    final total = wins + losses;
    return BacktestResult(
      totalTrades: total,
      wins: wins,
      losses: losses,
      winRate: total == 0 ? 0 : wins / total * 100,
      netProfitPercent: equity,
      maxDrawdownPercent: maxDrawdown,
      peakEquityPercent: peak,
      currentDrawdownPercent: peak - equity,
      drawdownRecovered: equity >= peak,
      trades: trades,
      profitFactor: grossLoss == 0
          ? (grossProfit > 0 ? double.infinity : 0)
          : grossProfit / grossLoss,
      averageWinPercent: wins == 0 ? 0 : grossProfit / wins,
      averageLossPercent: losses == 0 ? 0 : grossLoss / losses,
      maxConsecutiveWins: maxWinStreak,
      maxConsecutiveLosses: maxLossStreak,
      equityCurvePercent: equityCurve,
    );
  }
}
