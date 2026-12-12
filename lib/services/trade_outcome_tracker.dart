import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class TradeStorage {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
}

class SecureTradeStorage implements TradeStorage {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read({required String key}) {
    return _storage.read(key: key);
  }

  @override
  Future<void> write({required String key, required String value}) {
    return _storage.write(key: key, value: value);
  }
}

class TradeOutcomeTracker {
  Duration _timeframeDuration(String timeframe) {
    switch (timeframe) {
      case '1m':
        return const Duration(minutes: 1);
      case '5m':
        return const Duration(minutes: 5);
      case '15m':
        return const Duration(minutes: 15);
      case '30m':
        return const Duration(minutes: 30);
      case '1H':
        return const Duration(hours: 1);
      case '4H':
        return const Duration(hours: 4);
      case '1D':
        return const Duration(days: 1);
      default:
        return const Duration(minutes: 15);
    }
  }

  DateTime? _parseUtcCandleTime(dynamic value) {
    final raw = value?.toString().trim();
    if (raw == null || raw.isEmpty) return null;

    final normalized = raw.contains('T') ? raw : raw.replaceFirst(' ', 'T');
    final hasTimezone =
        normalized.endsWith('Z') ||
        RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(normalized);

    return DateTime.tryParse(hasTimezone ? normalized : '${normalized}Z')
        ?.toUtc();
  }

  static const _tradesKey = 'tracked_forex_trades_v1';
  static const _signalsKey = 'tracked_forex_last_signals_v1';

  final TradeStorage _storage;

  TradeOutcomeTracker({TradeStorage? storage})
    : _storage = storage ?? SecureTradeStorage();

  Future<List<Map<String, dynamic>>> loadTrades() async {
    final raw = await _storage.read(key: _tradesKey);
    if (raw == null || raw.isEmpty) return [];

    try {
      final decoded = jsonDecode(raw) as List;
      return decoded
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveTrades(List<Map<String, dynamic>> trades) async {
    await _storage.write(key: _tradesKey, value: jsonEncode(trades));
  }

  Future<Map<String, dynamic>> loadLastSignals() async {
    final raw = await _storage.read(key: _signalsKey);
    if (raw == null || raw.isEmpty) return {};

    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  Future<void> saveLastSignals(Map<String, dynamic> signals) async {
    await _storage.write(key: _signalsKey, value: jsonEncode(signals));
  }

  Future<List<Map<String, dynamic>>> recordSignal({
    required String asset,
    required String timeframe,
    required String direction,
    required double entryPrice,
    required double stopLoss,
    required double takeProfit,
    required int confidence,
  }) async {
    final key = '$asset|$timeframe';
    final lastSignals = await loadLastSignals();
    final previousDirection = lastSignals[key]?.toString() ?? 'NEUTRAL';

    if (direction == previousDirection) return loadTrades();

    lastSignals[key] = direction;

    if (direction != 'BUY' && direction != 'SELL') {
      await saveLastSignals(lastSignals);
      return loadTrades();
    }

    final trades = await loadTrades();
    trades.add({
      'id': '${DateTime.now().microsecondsSinceEpoch}_${asset}_$timeframe',
      'asset': asset,
      'timeframe': timeframe,
      'direction': direction,
      'confidence': confidence,
      'entryPrice': entryPrice,
      'stopLoss': stopLoss,
      'takeProfit': takeProfit,
      'createdAt': DateTime.now().toIso8601String(),
      'status': 'OPEN',
      'closedAt': null,
      'exitPrice': null,
      'resultReason': 'Trade is open',
    });

    await saveTrades(trades);
    await saveLastSignals(lastSignals);
    return trades;
  }

  Future<List<Map<String, dynamic>>> updateBrokerResult({
    required String tradeId,
    required String result,
  }) async {
    const allowedResults = {'WIN', 'LOSS', 'OPEN'};
    if (!allowedResults.contains(result)) {
      throw ArgumentError.value(result, 'result', 'Invalid MT5 result');
    }

    final trades = await loadTrades();
    final index = trades.indexWhere(
      (trade) => trade['id']?.toString() == tradeId,
    );
    if (index == -1) {
      throw ArgumentError.value(tradeId, 'tradeId', 'Trade not found');
    }

    trades[index]['brokerStatus'] = result;
    trades[index]['brokerUpdatedAt'] = DateTime.now().toIso8601String();
    await saveTrades(trades);
    return trades;
  }

  Future<List<Map<String, dynamic>>> updateOpenTrades({
    required String asset,
    required String timeframe,
    required List<Map<String, dynamic>> candles,
  }) async {
    final trades = await loadTrades();
    var changed = false;

    final orderedCandles = [...candles]
      ..sort(
        (a, b) => (a['datetime']?.toString() ?? '').compareTo(
          b['datetime']?.toString() ?? '',
        ),
      );
    final nowUtc = DateTime.now().toUtc();
    final candleDuration = _timeframeDuration(timeframe);

    // Daily candle timestamps may use the exchange timezone.
    // Do not auto-classify daily trade outcomes until timezone is verified.
    if (timeframe == '1D') return trades;

    for (final trade in trades) {
      if (trade['status'] != 'OPEN') continue;
      if (trade['asset'] != asset || trade['timeframe'] != timeframe) {
        continue;
      }

      final direction = trade['direction']?.toString();
      final entryTime = DateTime.tryParse(trade['createdAt']?.toString() ?? '');
      final sl = (trade['stopLoss'] as num?)?.toDouble();
      final tp = (trade['takeProfit'] as num?)?.toDouble();

      if (entryTime == null || sl == null || tp == null) continue;

      for (final candle in orderedCandles) {
        final candleTime = _parseUtcCandleTime(candle['datetime']);
        if (candleTime == null || !candleTime.isAfter(entryTime.toUtc())) {
          continue;
        }

        final candleCloseTime = candleTime.add(candleDuration);
        if (candleCloseTime.isAfter(nowUtc)) continue;

        final open = double.tryParse(candle['open']?.toString() ?? '');
        final high = double.tryParse(candle['high']?.toString() ?? '');
        final low = double.tryParse(candle['low']?.toString() ?? '');
        final close = double.tryParse(candle['close']?.toString() ?? '');

        final prices = [open, high, low, close];
        if (prices.any(
          (value) => value == null || !value.isFinite || value <= 0,
        )) {
          continue;
        }

        if (high! < open! ||
            high < close! ||
            low! > open ||
            low > close ||
            high < low) {
          continue;
        }

        if (direction != 'BUY' && direction != 'SELL') continue;

        final stopLossGap = direction == 'BUY' ? open <= sl : open >= sl;
        final takeProfitGap = direction == 'BUY' ? open >= tp : open <= tp;

        final hitTp = direction == 'BUY' ? high >= tp : low <= tp;
        final hitSl = direction == 'BUY' ? low <= sl : high >= sl;

        if (!stopLossGap && !takeProfitGap && !hitTp && !hitSl) continue;

        final gapAtOpen = stopLossGap || takeProfitGap;
        final bothTouched = !gapAtOpen && hitTp && hitSl;

        trade['status'] = bothTouched
            ? 'REVIEW'
            : stopLossGap || (!takeProfitGap && hitSl)
            ? 'LOSS'
            : 'WIN';
        trade['closedAt'] = candleTime.toIso8601String();
        trade['exitPrice'] = bothTouched
            ? null
            : gapAtOpen
            ? open
            : hitTp
            ? tp
            : sl;
        trade['resultReason'] = bothTouched
            ? 'TP and SL touched in the same candle'
            : stopLossGap
            ? 'Stop Loss gap: exited at candle open'
            : takeProfitGap
            ? 'Take Profit gap: exited at candle open'
            : hitTp
            ? 'Take Profit reached'
            : 'Stop Loss reached';

        changed = true;
        break;
      }
    }

    if (changed) await saveTrades(trades);
    return trades;
  }
}
