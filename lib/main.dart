import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import 'fvg_detector.dart';
import 'order_block_detector.dart';

import 'market_structure.dart';
import 'stateful_market_structure.dart';
import 'backtesting_engine.dart';
import 'atr_calculator.dart';
import 'services/api_key_service.dart';
import 'services/market_data_service.dart';
import 'services/trade_outcome_tracker.dart';
import 'services/liquidity_sweep_detector.dart';

int priceDecimals(String asset) {
  if (asset.startsWith("XAU")) return 2;
  if (asset.endsWith("JPY")) return 3;
  return 5;
}

void main() {
  runApp(const ForexAIAnalyzerApp());
}

Map<String, dynamic> _runBacktestInBackground(Map<String, dynamic> args) {
  final candles = (args["candles"] as List)
      .map((c) => Map<String, dynamic>.from(c as Map))
      .toList();

  final result = BacktestingEngine().run(
    asset: args["asset"] as String,
    timeframe: args["timeframe"] as String? ?? "15m",
    candles: candles,
    startDate: args["startDate"] == null
        ? null
        : DateTime.parse(args["startDate"] as String),
    endDate: args["endDate"] == null
        ? null
        : DateTime.parse(args["endDate"] as String),
    spreadPrice: (args["spreadPrice"] as num?)?.toDouble() ?? 0,
    slippagePrice: (args["slippagePrice"] as num?)?.toDouble() ?? 0,
  );

  return {
    "totalTrades": result.totalTrades,
    "wins": result.wins,
    "losses": result.losses,
    "winRate": result.winRate,
    "netProfitPercent": result.netProfitPercent,
    "maxDrawdownPercent": result.maxDrawdownPercent,
    "peakEquityPercent": result.peakEquityPercent,
    "currentDrawdownPercent": result.currentDrawdownPercent,
    "drawdownRecovered": result.drawdownRecovered,
    "profitFactor": result.profitFactor,
    "averageWinPercent": result.averageWinPercent,
    "averageLossPercent": result.averageLossPercent,
    "maxConsecutiveWins": result.maxConsecutiveWins,
    "maxConsecutiveLosses": result.maxConsecutiveLosses,
    "equityCurvePercent": result.equityCurvePercent,
    "trades": result.trades
        .map(
          (t) => {
            "direction": t.direction,
            "signalTime": t.signalTime,
            "entryTime": t.entryTime,
            "entryPrice": t.entryPrice,
            "stopLoss": t.stopLoss,
            "takeProfit": t.takeProfit,
            "exitTime": t.exitTime,
            "exitPrice": t.exitPrice,
            "result": t.result,
            "profitPercent": t.profitPercent,
            "riskCalculationMethod": t.riskCalculationMethod,
          },
        )
        .toList(),
  };
}

BacktestResult _backtestResultFromMap(Map<String, dynamic> data) {
  double number(String key) => (data[key] as num).toDouble();

  final trades = (data["trades"] as List).map((item) {
    final t = Map<String, dynamic>.from(item as Map);
    return BacktestTrade(
      direction: t["direction"] as String,
      signalTime: t["signalTime"] as String,
      entryTime: t["entryTime"] as String,
      entryPrice: (t["entryPrice"] as num).toDouble(),
      stopLoss: (t["stopLoss"] as num).toDouble(),
      takeProfit: (t["takeProfit"] as num).toDouble(),
      exitTime: t["exitTime"] as String?,
      exitPrice: (t["exitPrice"] as num?)?.toDouble(),
      result: t["result"] as String?,
      profitPercent: (t["profitPercent"] as num?)?.toDouble(),
      riskCalculationMethod: t["riskCalculationMethod"] as String,
    );
  }).toList();

  return BacktestResult(
    totalTrades: data["totalTrades"] as int,
    wins: data["wins"] as int,
    losses: data["losses"] as int,
    winRate: number("winRate"),
    netProfitPercent: number("netProfitPercent"),
    maxDrawdownPercent: number("maxDrawdownPercent"),
    peakEquityPercent: number("peakEquityPercent"),
    currentDrawdownPercent: number("currentDrawdownPercent"),
    drawdownRecovered: data["drawdownRecovered"] as bool,
    trades: trades,
    profitFactor: number("profitFactor"),
    averageWinPercent: number("averageWinPercent"),
    averageLossPercent: number("averageLossPercent"),
    maxConsecutiveWins: data["maxConsecutiveWins"] as int,
    maxConsecutiveLosses: data["maxConsecutiveLosses"] as int,
    equityCurvePercent: (data["equityCurvePercent"] as List)
        .map((v) => (v as num).toDouble())
        .toList(),
  );
}

class ForexAIAnalyzerApp extends StatelessWidget {
  const ForexAIAnalyzerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Forex AI Analyzer',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF080D16),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00C853),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const AnalyzerHome(),
    );
  }
}

class AnalyzerHome extends StatefulWidget {
  const AnalyzerHome({super.key});

  @override
  State<AnalyzerHome> createState() => _AnalyzerHomeState();
}

class _AnalyzerHomeState extends State<AnalyzerHome> {
  final AtrCalculator _atrCalculator = AtrCalculator();
  final TradeOutcomeTracker _tradeTracker = TradeOutcomeTracker();
  List<Map<String, dynamic>> _trackedTrades = [];
  bool _isTradeHistoryLoading = true;
  String selectedAsset = 'XAU/USD';
  String selectedTimeframe = '15m';
  int bottomIndex = 0;
  BacktestResult? backtestResult;
  bool isBacktesting = false;
  String? backtestMessage;
  String? backtestAsset;
  String? backtestTimeframe;
  int backtestCandleCount = 0;
  DateTime? backtestStartDate;
  DateTime? backtestEndDate;
  final Map<String, double> backtestSpreadByAsset = {
    "XAU/USD": 0,
    "EUR/USD": 0,
    "GBP/USD": 0,
    "USD/JPY": 0,
  };
  final Map<String, double> backtestSlippageByAsset = {
    "XAU/USD": 0,
    "EUR/USD": 0,
    "GBP/USD": 0,
    "USD/JPY": 0,
  };

  String signal = 'NEUTRAL';
  int signalConfidence = 50;
  int currentMomentumScore = 0;
  double? entryPrice;
  double? stopLossPrice;
  double? takeProfitPrice;
  String riskCalculationMethod = 'PERCENTAGE FALLBACK';
  final double stopLossPercent = 1.0;
  final double takeProfitPercent = 2.0;
  String signalDebug = "--";
  List<Map<String, String>> signalBreakdown = [];
  String marketPrice = '--';
  String marketChange = '--';
  bool isMarketLoading = false;
  Timer? _marketRefreshTimer;
  bool _isLoadingMarketData = false;
  DateTime? _apiCooldownUntil;
  final Map<String, Map<String, String>> _quoteCache = {};
  final List<String> _priceDiagnostics = [];
  List<Map<String, dynamic>> liveCandles = [];
  String? _lastSignalCalculationKey;

  List<Map<String, dynamic>> get _analysisCandles => liveCandles.length > 1
      ? liveCandles.skip(1).toList()
      : <Map<String, dynamic>>[];
  MarketStructure marketStructure = const MarketStructure(
    structure: 'NONE',
    trend: 'NEUTRAL',
    bos: false,
    choch: false,
  );
  final StatefulMarketStructure _statefulMarketStructure =
      StatefulMarketStructure();

  void _updateMarketStructure() {
    marketStructure = _statefulMarketStructure.update(
      asset: selectedAsset,
      candles: _analysisCandles,
    );
  }

  String _apiInterval(String timeframe) {
    switch (timeframe) {
      case '1m':
        return '1min';
      case '5m':
        return '5min';
      case '15m':
        return '15min';
      case '30m':
        return '30min';
      case '1H':
        return '1h';
      case '4H':
        return '4h';
      case '1D':
        return '1day';
      default:
        return '15min';
    }
  }

  String _candleCacheKey(String asset, String timeframe) {
    return '${asset.toUpperCase()}_${timeframe.toUpperCase()}';
  }

  final Map<String, List<Map<String, dynamic>>> _candleCache = {};
  final Map<String, List<Map<String, dynamic>>> _backtestCandleCache = {};
  String marketTrend = 'WAITING';
  String trendStrength = '--';
  Widget _buildMarketStructureCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'ICT / SMC Market Structure',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Structure: ${marketStructure.structure}',
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            'Trend: ${marketStructure.trend}',
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            'BOS: ${marketStructure.bos ? "YES" : "NO"}',
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            'CHOCH: ${marketStructure.choch ? "YES" : "NO"}',
            style: const TextStyle(color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildFvgCard() {
    final gaps = detectFairValueGaps(liveCandles);
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'FAIR VALUE GAPS (FVG)',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (gaps.isEmpty)
            const Text(
              'No FVG detected',
              style: TextStyle(color: Colors.white70),
            ),
          for (final gap in gaps.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${gap.direction} FVG',
                    style: TextStyle(
                      color: gap.direction == 'BULLISH'
                          ? Colors.greenAccent
                          : Colors.redAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Zone: ${gap.bottom} - ${gap.top}',
                    style: const TextStyle(color: Colors.white),
                  ),
                  Text(
                    'Size: ${gap.gapSize} | ${gap.filled ? "FILLED" : "UNFILLED"}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildOrderBlockCard() {
    final blocks = detectOrderBlocks(liveCandles);
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'ORDER BLOCKS',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (blocks.isEmpty)
            const Text(
              'No Order Block detected',
              style: TextStyle(color: Colors.white70),
            ),
          for (final block in blocks.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${block.direction} ORDER BLOCK',
                    style: TextStyle(
                      color: block.direction == 'BULLISH'
                          ? Colors.greenAccent
                          : Colors.redAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Zone: ${block.bottom} - ${block.top}',
                    style: const TextStyle(color: Colors.white),
                  ),
                  Text(
                    '${block.confirmed ? "CONFIRMED" : "UNCONFIRMED"} | ${block.status}',
                    style: TextStyle(
                      color: block.invalidated
                          ? Colors.redAccent
                          : block.filled
                          ? Colors.orangeAccent
                          : block.mitigated
                          ? Colors.amberAccent
                          : Colors.greenAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  final ApiKeyService _apiKeyService = ApiKeyService();
  final MarketDataService _marketDataService = MarketDataService();
  final TextEditingController _apiKeyController = TextEditingController();
  bool _apiKeySaved = false;

  @override
  void dispose() {
    _marketRefreshTimer?.cancel();
    _apiKeyController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _calculateSignal();
    _loadTradeHistory();
    _loadMarketData();
    _marketRefreshTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      if (mounted && !_isLoadingMarketData) {
        _loadMarketData();
      }
    });
  }

  String? _lastTradeRecordRequest;

  Future<void> _recordTradeSignal({
    required String direction,
    required double entry,
    required double stopLoss,
    required double takeProfit,
    required int confidence,
  }) async {
    final asset = selectedAsset;
    final timeframe = selectedTimeframe;
    final requestKey = '$asset|$timeframe|$direction';

    if (_lastTradeRecordRequest == requestKey) return;
    _lastTradeRecordRequest = requestKey;

    try {
      final trades = await _tradeTracker.recordSignal(
        asset: asset,
        timeframe: timeframe,
        direction: direction,
        entryPrice: entry,
        stopLoss: stopLoss,
        takeProfit: takeProfit,
        confidence: confidence,
      );

      if (!mounted) return;
      setState(() => _trackedTrades = trades);
    } catch (e) {
      debugPrint('Trade signal recording failed: $e');
    } finally {
      if (_lastTradeRecordRequest == requestKey) {
        _lastTradeRecordRequest = null;
      }
    }
  }

  Future<void> _setBrokerTradeOutcome(Map<String, dynamic> trade) async {
    final tradeId = trade['id']?.toString();
    if (tradeId == null || tradeId.isEmpty) return;

    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Set Exness MT5 Result'),
        content: const Text(
          'Choose the actual result shown in your MT5 account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'WIN'),
            child: const Text('WIN'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'LOSS'),
            child: const Text('LOSS'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'OPEN'),
            child: const Text('OPEN'),
          ),
        ],
      ),
    );

    if (selected == null) return;

    try {
      final trades = await _tradeTracker.updateBrokerResult(
        tradeId: tradeId,
        result: selected,
      );
      if (!mounted) return;
      setState(() => _trackedTrades = trades);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('MT5 result saved: $selected')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not save MT5 result: $e')));
    }
  }

  Future<void> _loadTradeHistory() async {
    try {
      final trades = await _tradeTracker.loadTrades();
      if (!mounted) return;
      setState(() {
        _trackedTrades = trades;
        _isTradeHistoryLoading = false;
      });
    } catch (e) {
      debugPrint('Trade history load failed: $e');
      if (mounted) {
        setState(() => _isTradeHistoryLoading = false);
      }
    }
  }

  Future<void> _loadMarketData() async {
    if (!mounted || _isLoadingMarketData) return;
    final cooldown = _apiCooldownUntil;
    if (cooldown != null && DateTime.now().isBefore(cooldown)) {
      if (mounted) {
        setState(() {
          marketChange =
              'API rate limit: retry after ${cooldown.difference(DateTime.now()).inMinutes + 1} min';
          isMarketLoading = false;
        });
      }
      return;
    }
    _isLoadingMarketData = true;

    final requestedAsset = selectedAsset;
    final requestedTimeframe = selectedTimeframe;
    final cacheKey = _candleCacheKey(requestedAsset, requestedTimeframe);
    final cached = _quoteCache[requestedAsset];
    if (cached != null) {
      setState(() {
        marketPrice = cached['price'] ?? '--';
        marketChange = cached['change'] ?? '--';
      });
    }
    setState(() {
      isMarketLoading = true;
    });

    try {
      final quote = requestedAsset == 'XAU/USD'
          ? <String, dynamic>{
              'price': await _marketDataService.getLatestPrice(requestedAsset),
            }
          : await _marketDataService.getQuote(requestedAsset);

      final rawApiPrice =
          quote['close']?.toString() ?? quote['price']?.toString() ?? '--';
      final previousPrice = marketPrice;
      final diagnostic =
          '${DateTime.now().toLocal().toString().substring(11, 19)} | API: $rawApiPrice | Prev: $previousPrice';

      if (mounted) {
        setState(() {
          _priceDiagnostics.insert(0, diagnostic);
          if (_priceDiagnostics.length > 10) {
            _priceDiagnostics.removeLast();
          }
        });
      }

      debugPrint(
        'PRICE DEBUG | asset=$requestedAsset | rawApiPrice=$rawApiPrice | previousPrice=$previousPrice',
      );

      if (!mounted || selectedAsset != requestedAsset) return;

      final price =
          double.tryParse(
            quote['close']?.toString() ?? quote['price']?.toString() ?? '',
          )?.toStringAsFixed(priceDecimals(requestedAsset)) ??
          '--';

      final change =
          double.tryParse(quote['percent_change']?.toString() ?? '')
              ?.toStringAsFixed(2) ??
          '--';

      _quoteCache[requestedAsset] = {
        'price': price,
        'change': change == '--' ? '--' : '$change%',
      };
      if (!mounted) return;

      setState(() {
        marketPrice = price;
        marketChange = change == '--' ? '--' : '$change%';
        isMarketLoading = false;
      });

      try {
        final candles = await _marketDataService.getTimeSeries(
          requestedAsset,
          interval: _apiInterval(requestedTimeframe),
          outputsize: 100,
        );

        if (!mounted ||
            selectedAsset != requestedAsset ||
            selectedTimeframe != requestedTimeframe) {
          return;
        }

        final values = candles['values'];

        if (values is List && values.isNotEmpty) {
          liveCandles = values
              .whereType<Map>()
              .map((candle) => Map<String, dynamic>.from(candle))
              .toList();

          liveCandles.sort(
            (a, b) => (b["datetime"]?.toString() ?? "").compareTo(
              a["datetime"]?.toString() ?? "",
            ),
          );
          _candleCache[cacheKey] = liveCandles;

          try {
            final updatedTrades = await _tradeTracker.updateOpenTrades(
              asset: requestedAsset,
              timeframe: requestedTimeframe,
              candles: liveCandles,
            );

            if (!mounted ||
                selectedAsset != requestedAsset ||
                selectedTimeframe != requestedTimeframe) {
              return;
            }

            setState(() => _trackedTrades = updatedTrades);
          } catch (e) {
            debugPrint('Trade outcome update failed: $e');
          }

          _updateMarketStructure();
          _calculateMarketTrend();

          if (mounted && _analysisCandles.isNotEmpty) {
            final completedCandleTime = _analysisCandles.first["datetime"]
                ?.toString();
            if (completedCandleTime != null && completedCandleTime.isNotEmpty) {
              final signalKey =
                  "$requestedAsset|$requestedTimeframe|$completedCandleTime";
              if (signalKey != _lastSignalCalculationKey) {
                _lastSignalCalculationKey = signalKey;
                _calculateSignal();
              }
            }
          }

          debugPrint('Live candles loaded: ${liveCandles.length}');
        }
      } catch (e) {
        debugPrint('Candlestick request skipped: $e');
      }
    } catch (e) {
      if (!mounted ||
          selectedAsset != requestedAsset ||
          selectedTimeframe != requestedTimeframe) {
        return;
      }

      final errorMessage = e.toString();
      if (errorMessage.contains('429') ||
          errorMessage.toLowerCase().contains('rate limit')) {
        _apiCooldownUntil = DateTime.now().add(const Duration(minutes: 15));
      }

      setState(() {
        if (marketPrice == '--' || marketPrice.isEmpty) {
          marketPrice = '--';
        }
        marketChange = errorMessage;
        isMarketLoading = false;
      });
    } finally {
      _isLoadingMarketData = false;
      if (mounted &&
          (selectedAsset != requestedAsset ||
              selectedTimeframe != requestedTimeframe)) {
        _loadMarketData();
      }
    }
  }

  Future<void> _runBacktest({bool loadOnly = false}) async {
    if (isBacktesting) return;

    if (!loadOnly) {
      final spread = backtestSpreadByAsset[selectedAsset] ?? 0;
      final slippage = backtestSlippageByAsset[selectedAsset] ?? 0;
      if (!spread.isFinite ||
          spread < 0 ||
          !slippage.isFinite ||
          slippage < 0) {
        setState(() {
          backtestMessage =
              "Enter valid non-negative Spread and Slippage values.";
        });
        return;
      }
    }

    final requestedAsset = selectedAsset;
    final requestedTimeframe = selectedTimeframe;
    final cacheKey = _candleCacheKey(requestedAsset, requestedTimeframe);

    setState(() {
      isBacktesting = true;
      backtestMessage = null;
    });

    try {
      var candles = _backtestCandleCache[cacheKey];

      if (candles == null) {
        final response = await _marketDataService.getTimeSeries(
          requestedAsset,
          interval: _apiInterval(requestedTimeframe),
          outputsize: 5000,
        );

        final values = response['values'];
        if (values is! List) {
          throw Exception('Historical candle data is unavailable');
        }

        candles = values
            .whereType<Map>()
            .map((candle) => Map<String, dynamic>.from(candle))
            .toList();

        candles.sort(
          (a, b) => (b['datetime']?.toString() ?? '').compareTo(
            a['datetime']?.toString() ?? '',
          ),
        );

        _backtestCandleCache[cacheKey] = candles;
      }

      if (!mounted) return;

      if (selectedAsset != requestedAsset ||
          selectedTimeframe != requestedTimeframe) {
        setState(() => isBacktesting = false);
        return;
      }

      if (candles.length < 11) {
        setState(() {
          backtestMessage = 'Need at least 11 historical candles';
          isBacktesting = false;
        });
        return;
      }

      if (loadOnly) {
        setState(() {
          backtestMessage = 'Historical candles loaded: ${candles!.length}';
          isBacktesting = false;
        });
        return;
      }

      final resultData =
          await compute<Map<String, dynamic>, Map<String, dynamic>>(
            _runBacktestInBackground,
            {
              "asset": requestedAsset,
              "timeframe": requestedTimeframe,
              "candles": candles,
              "startDate": backtestStartDate?.toIso8601String(),
              "endDate": backtestEndDate?.toIso8601String(),
              "spreadPrice": backtestSpreadByAsset[requestedAsset] ?? 0,
              "slippagePrice": backtestSlippageByAsset[requestedAsset] ?? 0,
            },
          );
      final result = _backtestResultFromMap(resultData);

      if (!mounted) return;

      setState(() {
        backtestResult = result;
        backtestAsset = requestedAsset;
        backtestTimeframe = requestedTimeframe;
        backtestCandleCount = candles!.length;
        isBacktesting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        backtestMessage = 'Backtest failed: $e';
        isBacktesting = false;
      });
    }
  }

  void _calculateMarketTrend() {
    if (_analysisCandles.length < 5) {
      marketTrend = 'WAITING';
      trendStrength = '--';
      return;
    }

    final recent = _analysisCandles.take(20).toList();

    final closes = recent
        .map((candle) => double.tryParse(candle['close']?.toString() ?? ''))
        .whereType<double>()
        .toList();

    if (closes.length < 5) {
      marketTrend = 'WAITING';
      trendStrength = '--';
      return;
    }

    final oldest = closes.last;
    final newest = closes.first;
    final changePercent = oldest == 0 ? 0 : ((newest - oldest) / oldest) * 100;

    if (changePercent >= 0.15) {
      marketTrend = 'UPTREND';
      trendStrength = '${changePercent.abs().toStringAsFixed(2)}%';
    } else if (changePercent <= -0.15) {
      marketTrend = 'DOWNTREND';
      trendStrength = '${changePercent.abs().toStringAsFixed(2)}%';
    } else {
      marketTrend = 'SIDEWAYS';
      trendStrength = '${changePercent.abs().toStringAsFixed(2)}%';
    }
  }

  void _calculateSignal() {
    if (_analysisCandles.length < 5) {
      setState(() {
        signal = 'NEUTRAL';
        signalConfidence = 50;
        entryPrice = null;
        stopLossPrice = null;
        takeProfitPrice = null;
      });
      return;
    }

    int score = 0;
    final liquidity = _liquidityLevels();
    final price = double.tryParse(marketPrice) ?? 0;
    if (liquidity["low"]! > 0 && price > 0) {
      if (price <= liquidity["low"]! * 1.001) score += 1;
    }
    if (liquidity["high"]! > 0 && price > 0) {
      if (price >= liquidity["high"]! * 0.999) score -= 1;
    }

    final liquidityLevelScore = score;
    final sweepScore = _liquiditySweepScore();
    score += sweepScore;

    final candleScore = _candlestickScore();
    score += candleScore;
    final beforeSrScore = score;
    final sr = _supportResistance();
    final currentPrice = double.tryParse(marketPrice);
    if (currentPrice != null && sr["support"]! > 0 && sr["resistance"]! > 0) {
      final range = sr["resistance"]! - sr["support"]!;
      if (range > 0) {
        final position = (currentPrice - sr["support"]!) / range;
        if (position < 0.25) score += 1;
        if (position > 0.75) score -= 1;
      }
    }
    final srScore = score - beforeSrScore;

    int trendScore = 0;
    if (marketTrend == 'UPTREND') trendScore = 2;
    if (marketTrend == 'DOWNTREND') trendScore = -2;
    score += trendScore;

    int momentumScore = 0;
    final closes = _analysisCandles
        .map((c) => double.tryParse(c['close']?.toString() ?? ''))
        .whereType<double>()
        .take(20)
        .toList();

    if (closes.length >= 5) {
      final recent = closes.take(5).reduce((a, b) => a + b) / 5;
      final older = closes.skip(5).take(5).toList();
      if (older.length >= 5) {
        final previous = older.reduce((a, b) => a + b) / older.length;
        if (recent > previous) momentumScore = 1;
        if (recent < previous) momentumScore = -1;
      }
    }
    score += momentumScore;

    int fvgScore = 0;
    String fvgReason = 'No active FVG at current price';
    if (price > 0) {
      for (final gap in detectFairValueGaps(_analysisCandles)) {
        if (!gap.filled && price >= gap.bottom && price <= gap.top) {
          fvgScore = gap.direction == 'BULLISH' ? 1 : -1;
          fvgReason = '${gap.direction} FVG zone contains current price';
          break;
        }
      }
    }
    score += fvgScore;

    int orderBlockScore = 0;
    String orderBlockReason = 'No active Order Block at current price';
    if (price > 0) {
      for (final block in detectOrderBlocks(_analysisCandles)) {
        if (block.confirmed &&
            !block.filled &&
            !block.invalidated &&
            price >= block.bottom &&
            price <= block.top) {
          orderBlockScore = block.direction == 'BULLISH' ? 1 : -1;
          orderBlockReason =
              '${block.direction} Order Block contains current price';
          break;
        }
      }
    }
    score += orderBlockScore;

    // Require trend and ICT/SMC structure to agree.
    // Block BUY / SELL while a CHOCH reversal is confirmed.
    final chochActive = marketStructure.choch;

    final trendAgreesBullish =
        !chochActive &&
        marketTrend == 'UPTREND' &&
        marketStructure.trend == 'BULLISH';
    final trendAgreesBearish =
        !chochActive &&
        marketTrend == 'DOWNTREND' &&
        marketStructure.trend == 'BEARISH';

    debugPrint(
      'SIGNAL DEBUG: total=$score, liquidity=$liquidityLevelScore, sweep=$sweepScore, candle=$candleScore, SR=$srScore, trendScore=$trendScore, momentum=$momentumScore, FVG=$fvgScore, OB=$orderBlockScore, trend=$marketTrend, structure=${marketStructure.trend}, candles=${_analysisCandles.length}',
    );

    String newSignal = 'NEUTRAL';
    int confidence = 50;

    if (trendAgreesBullish && score >= 3) {
      newSignal = 'BUY';
      confidence = 75;
    } else if (trendAgreesBearish && score <= -3) {
      newSignal = 'SELL';
      confidence = 75;
    }

    final decisionReason = newSignal == 'BUY'
        ? 'BUY: bullish trend and structure agree; score >= 3'
        : newSignal == 'SELL'
        ? 'SELL: bearish trend and structure agree; score <= -3'
        : chochActive
        ? 'NEUTRAL: CHOCH reversal detected; wait for trend confirmation'
        : marketTrend != 'UPTREND' && marketTrend != 'DOWNTREND'
        ? 'NEUTRAL: market trend is $marketTrend; direction is not confirmed'
        : marketStructure.trend != 'BULLISH' &&
              marketStructure.trend != 'BEARISH'
        ? 'NEUTRAL: market structure is not confirmed (${marketStructure.trend})'
        : !trendAgreesBullish && !trendAgreesBearish
        ? 'NEUTRAL: market trend and structure conflict'
        : 'NEUTRAL: score threshold not reached ($score; BUY >= 3, SELL <= -3)';

    final newBreakdown = <Map<String, String>>[
      {
        'name': 'Liquidity Level',
        'score': '$liquidityLevelScore',
        'reason': liquidityLevelScore > 0
            ? 'Price near liquidity low: bullish point'
            : liquidityLevelScore < 0
            ? 'Price near liquidity high: bearish point'
            : 'No liquidity-level point added',
      },
      {
        'name': 'Liquidity Sweep',
        'score': '$sweepScore',
        'reason': sweepScore > 0
            ? 'Bullish sweep contribution'
            : sweepScore < 0
            ? 'Bearish sweep contribution'
            : 'No sweep contribution',
      },
      {
        'name': 'Candlestick',
        'score': '$candleScore',
        'reason': candleScore > 0
            ? 'Bullish candle contribution'
            : candleScore < 0
            ? 'Bearish candle contribution'
            : 'No candle contribution',
      },
      {
        'name': 'Support / Resistance',
        'score': '$srScore',
        'reason': srScore > 0
            ? 'Price in lower range near support'
            : srScore < 0
            ? 'Price in upper range near resistance'
            : 'No support/resistance point added',
      },
      {'name': 'Market Trend', 'score': '$trendScore', 'reason': marketTrend},
      {
        'name': 'Market Structure',
        'score': '0',
        'reason': marketStructure.trend == 'BULLISH'
            ? 'Bullish structure confirmed: ${marketStructure.structure}'
            : marketStructure.trend == 'BEARISH'
            ? 'Bearish structure confirmed: ${marketStructure.structure}'
            : 'Market structure not confirmed: ${marketStructure.structure}',
      },
      {
        'name': 'BOS / CHOCH',
        'score': '0',
        'reason': marketStructure.choch
            ? 'CHOCH confirmed: possible trend reversal detected'
            : marketStructure.bos
            ? 'BOS confirmed: continuation break detected'
            : 'No confirmed BOS or CHOCH',
      },
      {
        'name': 'Trend Confirmation',
        'score': '0',
        'reason': trendAgreesBullish
            ? 'Bullish trend and market structure agree'
            : trendAgreesBearish
            ? 'Bearish trend and market structure agree'
            : chochActive
            ? 'CHOCH detected: wait for trend confirmation'
            : 'Trend and market structure are not aligned',
      },
      {
        'name': 'Momentum',
        'score': '$momentumScore',
        'reason': momentumScore > 0
            ? 'Recent average closes are rising'
            : momentumScore < 0
            ? 'Recent average closes are falling'
            : 'Momentum is neutral or insufficient',
      },
      {'name': 'Fair Value Gap', 'score': '$fvgScore', 'reason': fvgReason},
      {
        'name': 'Order Block',
        'score': '$orderBlockScore',
        'reason': orderBlockReason,
      },
      {'name': 'Final Decision', 'score': '$score', 'reason': decisionReason},
    ];

    final entry = double.tryParse(marketPrice);
    final calculatedEntry = newSignal != 'NEUTRAL' && entry != null && entry > 0
        ? entry
        : null;
    final atr = _atrCalculator.calculate(_analysisCandles);
    final atrRisk = calculatedEntry != null && atr != null
        ? _atrCalculator.calculateRisk(
            direction: newSignal,
            entryPrice: calculatedEntry,
            atr: atr,
          )
        : null;
    final calculatedStopLoss = calculatedEntry == null
        ? null
        : atrRisk?["stopLoss"] ??
              (newSignal == 'BUY'
                  ? calculatedEntry * (1 - stopLossPercent / 100)
                  : calculatedEntry * (1 + stopLossPercent / 100));
    final calculatedTakeProfit = calculatedEntry == null
        ? null
        : atrRisk?["takeProfit"] ??
              (newSignal == 'BUY'
                  ? calculatedEntry * (1 + takeProfitPercent / 100)
                  : calculatedEntry * (1 - takeProfitPercent / 100));

    setState(() {
      entryPrice = calculatedEntry;
      stopLossPrice = calculatedStopLoss;
      takeProfitPrice = calculatedTakeProfit;
      riskCalculationMethod = calculatedEntry == null
          ? 'WAITING'
          : atrRisk != null
          ? 'ATR-BASED'
          : 'PERCENTAGE FALLBACK';
      signal = newSignal;
      signalConfidence = confidence;
      currentMomentumScore = momentumScore;
      signalBreakdown = newBreakdown;
      signalDebug =
          "Score: $score | Trend: $marketTrend | Structure: ${marketStructure.trend}";
    });

    if (calculatedEntry != null &&
        calculatedStopLoss != null &&
        calculatedTakeProfit != null) {
      _recordTradeSignal(
        direction: newSignal,
        entry: calculatedEntry,
        stopLoss: calculatedStopLoss,
        takeProfit: calculatedTakeProfit,
        confidence: confidence,
      );
    } else {
      _recordTradeSignal(
        direction: 'NEUTRAL',
        entry: 0,
        stopLoss: 0,
        takeProfit: 0,
        confidence: confidence,
      );
    }
  }

  String _candlestickLabel() {
    final score = _candlestickScore();
    if (score >= 2) return "Bullish";
    if (score <= -2) return "Bearish";
    return "Neutral";
  }

  String _liquidityLabel() {
    final score = _liquiditySweepScore();
    if (score > 0) return "Bullish Sweep";
    if (score < 0) return "Bearish Sweep";
    return "No Sweep";
  }

  Map<String, double> _supportResistance() {
    if (_analysisCandles.length < 10) return {"support": 0, "resistance": 0};

    final recent = _analysisCandles.take(20).toList();
    final highs = recent
        .map((c) => double.tryParse(c["high"]?.toString() ?? ""))
        .whereType<double>()
        .toList();
    final lows = recent
        .map((c) => double.tryParse(c["low"]?.toString() ?? ""))
        .whereType<double>()
        .toList();

    if (highs.isEmpty || lows.isEmpty) return {"support": 0, "resistance": 0};

    return {
      "support": lows.reduce(math.min),
      "resistance": highs.reduce(math.max),
    };
  }

  int _candlestickScore() {
    if (_analysisCandles.length < 2) return 0;

    final current = _analysisCandles[0];
    final previous = _analysisCandles[1];

    final open = double.tryParse(current["open"]?.toString() ?? "");
    final high = double.tryParse(current["high"]?.toString() ?? "");
    final low = double.tryParse(current["low"]?.toString() ?? "");
    final close = double.tryParse(current["close"]?.toString() ?? "");

    final prevOpen = double.tryParse(previous["open"]?.toString() ?? "");
    final prevClose = double.tryParse(previous["close"]?.toString() ?? "");

    if ([open, high, low, close, prevOpen, prevClose].any((v) => v == null)) {
      return 0;
    }

    int score = 0;

    final body = (close! - open!).abs();
    final upperWick = high! - math.max(open, close);
    final lowerWick = math.min(open, close) - low!;

    if (close > open && lowerWick > body * 2) {
      score += 2;
    }

    if (close < open && upperWick > body * 2) {
      score -= 2;
    }

    if (close > open &&
        prevClose! < prevOpen! &&
        close > prevOpen &&
        open < prevClose) {
      score += 2;
    }

    if (close < open &&
        prevClose! > prevOpen! &&
        close < prevOpen &&
        open > prevClose) {
      score -= 2;
    }

    return score.clamp(-2, 2);
  }

  int _liquiditySweepScore() {
    return const LiquiditySweepDetector().sweepScore(_analysisCandles);
  }

  Map<String, double> _liquidityLevels() {
    return const LiquiditySweepDetector().liquidityLevels(_analysisCandles);
  }

  final List<String> assets = ['XAU/USD', 'EUR/USD', 'GBP/USD', 'USD/JPY'];

  final List<String> timeframes = ['1m', '5m', '15m', '30m', '1H', '4H', '1D'];
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B111D),
        elevation: 0,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFF00C853),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.auto_graph, color: Colors.black),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Forex AI',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
                Text(
                  'Market Analyzer',
                  style: TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _isLoadingMarketData ? null : _loadMarketData,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () {},
            icon: const Icon(Icons.notifications_none),
          ),
        ],
      ),
      body: _buildBody(),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF0B111D),
        selectedIndex: bottomIndex,
        onDestinationSelected: (index) {
          setState(() {
            bottomIndex = index;
          });
          if (index == 3) {
            _runBacktest(loadOnly: true);
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Analyzer',
          ),
          NavigationDestination(icon: Icon(Icons.show_chart), label: 'Charts'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
          NavigationDestination(
            icon: Icon(Icons.assessment_outlined),
            selectedIcon: Icon(Icons.assessment),
            label: "Backtest",
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: "Settings",
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (bottomIndex == 1) {
      return _buildChartPage();
    }

    if (bottomIndex == 2) {
      return _buildHistoryPage();
    }

    if (bottomIndex == 3) return _buildBacktestingPage();

    if (bottomIndex == 4) {
      return _buildSettingsPage();
    }

    return _buildAnalyzerPage();
  }

  Widget _buildAnalyzerPage() {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildAssetSelector(),
            const SizedBox(height: 12),
            _buildMarketHeader(),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: isBacktesting ? null : _runBacktest,
                icon: const Icon(Icons.play_arrow),
                label: Text(isBacktesting ? "Running..." : "RUN BACKTEST"),
              ),
            ),
            _buildSignalCard(),
            const SizedBox(height: 14),
            _buildChartCard(),
            const SizedBox(height: 14),
            _buildMarketStructureCard(),
            const SizedBox(height: 14),
            _buildFvgCard(),
            const SizedBox(height: 14),
            _buildOrderBlockCard(),
            const SizedBox(height: 14),
            _buildAnalysisGrid(),
            const SizedBox(height: 14),
            _buildNewsCard(),
            const SizedBox(height: 14),
            _buildFinalAnalysisCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildAssetSelector() {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: assets.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final asset = assets[index];
          final selected = asset == selectedAsset;

          return GestureDetector(
            onTap: () {
              setState(() {
                selectedAsset = asset;
                final cached = _quoteCache[asset];
                marketPrice = cached?["price"] ?? "--";
                marketChange = cached?["change"] ?? "--";
              });
              _loadMarketData();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0xFF00C853)
                    : const Color(0xFF111927),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? const Color(0xFF00C853) : Colors.white10,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                asset,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: selected ? Colors.black : Colors.white70,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMarketHeader() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _boxDecoration(),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selectedAsset,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Gold / Forex Market',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                isMarketLoading ? 'Loading...' : marketPrice,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                marketChange,
                style: TextStyle(
                  color: marketChange.startsWith('-')
                      ? Colors.redAccent
                      : const Color(0xFF00C853),
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (_priceDiagnostics.isNotEmpty) ...[
                const SizedBox(height: 6),
                ..._priceDiagnostics.map(
                  (line) => Text(
                    line,
                    style: const TextStyle(color: Colors.white54, fontSize: 9),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSignalCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF063D27), Color(0xFF0C171F)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF00C853)),
      ),
      child: Column(
        children: [
          const Row(
            children: [
              Icon(Icons.psychology, color: Color(0xFF00C853), size: 28),
              SizedBox(width: 10),
              Text(
                'AI MARKET SIGNAL',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            signal,
            style: TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w900,
              color: signal == 'BUY'
                  ? const Color(0xFF00E676)
                  : signal == 'SELL'
                  ? Colors.redAccent
                  : Colors.amber,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            signal == 'BUY'
                ? 'Bullish market structure detected'
                : signal == 'SELL'
                ? 'Bearish market structure detected'
                : marketStructure.trend == 'BULLISH'
                ? 'Bullish structure; signal not confirmed'
                : marketStructure.trend == 'BEARISH'
                ? 'Bearish structure; signal not confirmed'
                : 'Market direction is unclear',
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _metric(
                  'Confidence',
                  '$signalConfidence%',
                  Icons.verified,
                ),
              ),
              Expanded(child: _metric('Risk', 'Medium', Icons.warning_amber)),
              Expanded(
                child: _metric(
                  'Trend',
                  signal == 'BUY'
                      ? 'Bullish'
                      : signal == 'SELL'
                      ? 'Bearish'
                      : 'Neutral',
                  signal == 'BUY'
                      ? Icons.trending_up
                      : signal == 'SELL'
                      ? Icons.trending_down
                      : Icons.remove_circle_outline,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            signalDebug,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFF101923),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'RISK MANAGEMENT',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (entryPrice == null ||
                      stopLossPrice == null ||
                      takeProfitPrice == null)
                    const Text(
                      'Waiting for a valid BUY / SELL signal...',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    )
                  else ...[
                    _riskRow('Entry Price', entryPrice!),
                    _riskRow('Stop Loss', stopLossPrice!),
                    _riskRow('Take Profit', takeProfitPrice!),
                    Row(
                      children: [
                        const Text(
                          'Calculation Method',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const Spacer(),
                        Text(
                          riskCalculationMethod,
                          style: TextStyle(
                            color: riskCalculationMethod == 'ATR-BASED'
                                ? Colors.greenAccent
                                : Colors.orangeAccent,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Colors.white24),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Risk / Reward',
                          style: TextStyle(color: Colors.white70),
                        ),
                        Text(
                          '1 : 2',
                          style: TextStyle(
                            color: Colors.greenAccent,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Divider(color: Colors.white24),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'SIGNAL SCORE BREAKDOWN',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
                letterSpacing: 0.8,
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (signalBreakdown.isEmpty)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Waiting for sufficient candle data...',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            )
          else
            ...signalBreakdown.map((item) {
              final itemScore = int.tryParse(item['score'] ?? '0') ?? 0;
              final scoreColor = itemScore > 0
                  ? const Color(0xFF00E676)
                  : itemScore < 0
                  ? Colors.redAccent
                  : Colors.white54;

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item['name'] ?? 'Analysis',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item['reason'] ?? '',
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      itemScore > 0 ? '+$itemScore' : '$itemScore',
                      style: TextStyle(
                        color: scoreColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 8),
          const Text(
            'Note: Confidence is an internal display score, not a verified win probability.',
            style: TextStyle(color: Colors.white54, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _riskRow(String label, double price) {
    final decimals = priceDecimals(selectedAsset);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text(
            price.toStringAsFixed(decimals),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(String title, String value, IconData icon) {
    return Column(
      children: [
        Icon(icon, size: 18, color: const Color(0xFF00C853)),
        const SizedBox(height: 5),
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(
          title,
          style: const TextStyle(fontSize: 10, color: Colors.white54),
        ),
      ],
    );
  }

  Widget _buildChartCard() {
    return Container(
      decoration: _boxDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                'Price Chart',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: selectedTimeframe,
                  dropdownColor: const Color(0xFF111927),
                  items: timeframes.map((time) {
                    return DropdownMenuItem<String>(
                      value: time,
                      child: Text(time, style: const TextStyle(fontSize: 13)),
                    );
                  }).toList(),
                  onChanged: (value) {
                    if (value == null) return;

                    setState(() {
                      selectedTimeframe = value;
                    });
                    _loadMarketData();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 260,
            width: double.infinity,
            child: CustomPaint(
              painter: CandleChartPainter(
                asset: selectedAsset,
                candles: liveCandles,
                fvgGaps: detectFairValueGaps(liveCandles),
                orderBlocks: detectOrderBlocks(liveCandles),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalysisGrid() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'AI Analysis',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.35,
          children: [
            _analysisCard(
              'ICT',
              _liquidityLabel(),
              _liquidityLabel() == 'Bullish Sweep'
                  ? 'Sell-side liquidity swept'
                  : _liquidityLabel() == 'Bearish Sweep'
                  ? 'Buy-side liquidity swept'
                  : 'No confirmed liquidity sweep',
              Icons.track_changes,
            ),
            _analysisCard(
              'SMC',
              marketStructure.trend,
              '${marketStructure.structure} | ${marketStructure.choch
                  ? 'CHOCH confirmed'
                  : marketStructure.bos
                  ? 'BOS confirmed'
                  : 'No confirmed BOS / CHOCH'}',
              Icons.account_tree,
            ),
            _analysisCard(
              'Patterns',
              _candlestickLabel(),
              _candlestickLabel() == 'Bullish'
                  ? 'Bullish candle pattern detected'
                  : _candlestickLabel() == 'Bearish'
                  ? 'Bearish candle pattern detected'
                  : 'No strong candle pattern',
              Icons.candlestick_chart,
            ),
            _analysisCard(
              'Liquidity',
              _liquidityLabel(),
              _liquidityLabel() == 'Bullish Sweep'
                  ? 'Sell-side liquidity swept'
                  : _liquidityLabel() == 'Bearish Sweep'
                  ? 'Buy-side liquidity swept'
                  : 'No liquidity sweep detected',
              Icons.water_drop,
            ),
            _analysisCard(
              'Momentum',
              currentMomentumScore > 0
                  ? 'Bullish'
                  : currentMomentumScore < 0
                  ? 'Bearish'
                  : 'Neutral',
              currentMomentumScore > 0
                  ? 'Recent average closes are rising'
                  : currentMomentumScore < 0
                  ? 'Recent average closes are falling'
                  : 'Momentum is neutral or insufficient',
              Icons.speed,
            ),
          ],
        ),
      ],
    );
  }

  Widget _analysisCard(
    String title,
    String value,
    String description,
    IconData icon,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _boxDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF00C853), size: 22),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          Text(
            value,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: Color(0xFF00E676),
            ),
          ),
          const SizedBox(height: 3),
          Expanded(
            child: Text(
              description,
              style: const TextStyle(fontSize: 10, color: Colors.white60),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewsCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: _boxDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.public, color: Color(0xFF00C853)),
              SizedBox(width: 8),
              Text(
                'WORLD NEWS',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _newsRow(
            'US Dollar weakens as market expects rate cuts',
            'USD',
            Icons.currency_exchange,
          ),
          const Divider(color: Colors.white10),
          _newsRow(
            'Gold demand remains strong amid uncertainty',
            'GOLD',
            Icons.auto_graph,
          ),
          const Divider(color: Colors.white10),
          _newsRow(
            'Global markets monitor central bank decisions',
            'MARKET',
            Icons.account_balance,
          ),
        ],
      ),
    );
  }

  Widget _newsRow(String title, String category, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF111927),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: const Color(0xFF00C853)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  category,
                  style: const TextStyle(fontSize: 10, color: Colors.white54),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, size: 18, color: Colors.white38),
        ],
      ),
    );
  }

  Widget _buildFinalAnalysisCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF101923),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF263445)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome, color: Color(0xFF00E676)),
              SizedBox(width: 8),
              Text(
                'FINAL AI ANALYSIS',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            signal,
            style: TextStyle(
              color: signal == 'BUY'
                  ? const Color(0xFF00E676)
                  : signal == 'SELL'
                  ? const Color(0xFFFF5252)
                  : Colors.white70,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            signal == 'BUY'
                ? 'Bullish conditions meet the current signal rules.'
                : signal == 'SELL'
                ? 'Bearish conditions meet the current signal rules.'
                : 'No trade direction is confirmed by the current rules.',
            style: const TextStyle(color: Colors.white70, height: 1.4),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _finalMetric('Structure', marketStructure.trend)),
              Expanded(
                child: _finalMetric(
                  'Momentum',
                  currentMomentumScore > 0
                      ? 'Bullish'
                      : currentMomentumScore < 0
                      ? 'Bearish'
                      : 'Neutral',
                ),
              ),
              Expanded(
                child: _finalMetric('Signal Score', '$signalConfidence/100'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Internal score only — not a win probability.',
            style: TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _finalMetric(String title, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(color: Colors.white54, fontSize: 10),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: Color(0xFF00E676),
          ),
        ),
      ],
    );
  }

  Widget _buildChartPage() {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Advanced Charts',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Multi-timeframe market analysis',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: _boxDecoration(),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        selectedAsset,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF063D27),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'LIVE',
                          style: TextStyle(
                            color: Color(0xFF00E676),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 330,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: CandleChartPainter(
                        asset: selectedAsset,
                        candles: liveCandles,
                        fvgGaps: detectFairValueGaps(liveCandles),
                        orderBlocks: detectOrderBlocks(liveCandles),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryPage() {
    final wins = _trackedTrades.where((t) => t['status'] == 'WIN').length;
    final losses = _trackedTrades.where((t) => t['status'] == 'LOSS').length;
    final open = _trackedTrades.where((t) => t['status'] == 'OPEN').length;
    final review = _trackedTrades.where((t) => t['status'] == 'REVIEW').length;
    final completed = wins + losses;
    final winRate = completed == 0 ? 0.0 : wins / completed * 100;
    final mt5Wins = _trackedTrades
        .where((t) => t['brokerStatus'] == 'WIN')
        .length;
    final mt5Losses = _trackedTrades
        .where((t) => t['brokerStatus'] == 'LOSS')
        .length;
    final mt5Completed = mt5Wins + mt5Losses;
    final mt5WinRate = mt5Completed == 0 ? 0.0 : mt5Wins / mt5Completed * 100;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Trade History',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Tracked AI signals and trade outcomes',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 16),
            if (_isTradeHistoryLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(28),
                  child: CircularProgressIndicator(),
                ),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: _historyStat('TOTAL', '${_trackedTrades.length}'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _historyStat('WINS', '$wins')),
                  const SizedBox(width: 8),
                  Expanded(child: _historyStat('LOSSES', '$losses')),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _historyStat('OPEN', '$open')),
                  const SizedBox(width: 8),
                  Expanded(child: _historyStat('REVIEW', '$review')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _historyStat(
                      'WIN RATE',
                      '${winRate.toStringAsFixed(1)}%',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'EXNESS MT5 RESULTS',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _historyStat('MT5 WINS', '$mt5Wins')),
                  const SizedBox(width: 8),
                  Expanded(child: _historyStat('MT5 LOSSES', '$mt5Losses')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _historyStat(
                      'MT5 WIN RATE',
                      '${mt5WinRate.toStringAsFixed(1)}%',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_trackedTrades.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: _boxDecoration(),
                  child: const Column(
                    children: [
                      Icon(Icons.history, size: 38, color: Colors.white38),
                      SizedBox(height: 10),
                      Text(
                        'No tracked trades yet',
                        style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 5),
                      Text(
                        'New BUY and SELL signals will appear here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                )
              else
                ..._trackedTrades.reversed.map(_tradeHistoryCard),
              const SizedBox(height: 12),
              const Text(
                'Win rate uses completed WIN and LOSS trades only. '
                'REVIEW and OPEN trades are excluded. '
                'Outcomes are evaluated using Twelve Data candles, '
                'not actual broker executions.',
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _historyStat(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
      decoration: _boxDecoration(),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 9),
          ),
        ],
      ),
    );
  }

  String _tradePriceLabel(dynamic value, String asset) {
    final price = double.tryParse(value?.toString() ?? '');
    if (price == null) return '--';
    final decimals = asset.startsWith('XAU')
        ? 2
        : asset.endsWith('JPY')
        ? 3
        : 5;
    return price.toStringAsFixed(decimals);
  }

  Widget _tradeHistoryCard(Map<String, dynamic> trade) {
    final asset = trade['asset']?.toString() ?? '--';
    final direction = trade['direction']?.toString() ?? '--';
    final status = trade['status']?.toString() ?? 'OPEN';
    final isBuy = direction == 'BUY';
    final statusColor = status == 'WIN'
        ? const Color(0xFF00E676)
        : status == 'LOSS'
        ? Colors.redAccent
        : status == 'REVIEW'
        ? Colors.orangeAccent
        : Colors.lightBlueAccent;

    final created = DateTime.tryParse(trade['createdAt']?.toString() ?? '');
    final timeLabel = created == null
        ? '--'
        : created.toLocal().toString().substring(0, 16);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: _boxDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isBuy ? Icons.trending_up : Icons.trending_down,
                color: isBuy ? const Color(0xFF00E676) : Colors.redAccent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '$asset  •  ${trade['timeframe'] ?? '--'}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Text(
                status,
                style: TextStyle(
                  color: statusColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            '$direction  •  Signal score: ${trade['confidence'] ?? '--'}',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 5),
          Text(
            timeLabel,
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
          const Divider(color: Colors.white12, height: 20),
          Row(
            children: [
              Expanded(
                child: _historyPrice(
                  'ENTRY',
                  _tradePriceLabel(trade['entryPrice'], asset),
                ),
              ),
              Expanded(
                child: _historyPrice(
                  'STOP LOSS',
                  _tradePriceLabel(trade['stopLoss'], asset),
                ),
              ),
              Expanded(
                child: _historyPrice(
                  'TAKE PROFIT',
                  _tradePriceLabel(trade['takeProfit'], asset),
                ),
              ),
            ],
          ),
          if (trade['resultReason'] != null) ...[
            const SizedBox(height: 10),
            Text(
              'Twelve Data: ${trade['resultReason']}',
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'MT5 RESULT: ${trade['brokerStatus'] ?? 'NOT SET'}',
                  style: TextStyle(
                    color: trade['brokerStatus'] == 'WIN'
                        ? const Color(0xFF00E676)
                        : trade['brokerStatus'] == 'LOSS'
                        ? Colors.redAccent
                        : Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _setBrokerTradeOutcome(trade),
                child: const Text('SET MT5 RESULT'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _historyPrice(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: Colors.white38, fontSize: 9)),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsPage() {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Settings',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Customize your AI analyzer',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 16),
            _settingsTile(
              Icons.notifications_none,
              'Notifications',
              'Signal alerts and market updates',
              true,
            ),
            _settingsTile(
              Icons.public,
              'World News',
              'Include global market news',
              true,
            ),
            _settingsTile(
              Icons.psychology,
              'AI Analysis',
              'Enable multi-factor analysis',
              true,
            ),
            _settingsTile(
              Icons.show_chart,
              'Price Alerts',
              'Notify when price reaches a level',
              false,
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: _boxDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Twelve Data API',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Connect live forex and gold market data',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _apiKeyController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'API Key',
                      hintText: 'Paste your Twelve Data API key',
                      prefixIcon: const Icon(Icons.key_outlined),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.save_outlined),
                        onPressed: _saveApiKey,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saveApiKey,
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('Save API Key Securely'),
                    ),
                  ),
                  if (_apiKeySaved) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'API key saved securely on this device.',
                      style: TextStyle(color: Color(0xFF00C853), fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: _boxDecoration(),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Analysis Engine',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'World News → Price Action → '
                    'Chart Patterns → ICT → SMC → '
                    'Momentum → Final Signal',
                    style: TextStyle(color: Colors.white70, height: 1.5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const Center(
              child: Text(
                'Forex AI Analyzer',
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
            ),
            const SizedBox(height: 4),
            const Center(
              child: Text(
                'Version 1.0.0',
                style: TextStyle(color: Colors.white24, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveApiKey() async {
    final key = _apiKeyController.text.trim();

    if (key.isEmpty) {}

    await _apiKeyService.saveApiKey(key);

    if (!mounted) {}

    setState(() {
      _apiKeySaved = true;
    });

    _apiKeyController.clear();
  }

  Widget _settingsTile(
    IconData icon,
    String title,
    String subtitle,
    bool enabled,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: _boxDecoration(),
      child: SwitchListTile(
        value: enabled,
        onChanged: (value) {},
        secondary: Icon(icon, color: const Color(0xFF00C853)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        activeThumbColor: const Color(0xFF00C853),
      ),
    );
  }

  Future<void> _pickBacktestDate({
    required bool isStart,
    required DateTime firstDate,
    required DateTime lastDate,
  }) async {
    final minDate = isStart ? firstDate : (backtestStartDate ?? firstDate);
    final maxDate = isStart ? (backtestEndDate ?? lastDate) : lastDate;

    var initialDate =
        (isStart ? backtestStartDate : backtestEndDate) ??
        (isStart ? firstDate : lastDate);

    if (initialDate.isBefore(minDate)) initialDate = minDate;
    if (initialDate.isAfter(maxDate)) initialDate = maxDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: minDate,
      lastDate: maxDate,
    );

    if (picked == null || !mounted) return;

    setState(() {
      if (isStart) {
        backtestStartDate = picked;
      } else {
        backtestEndDate = picked;
      }
      backtestResult = null;
    });
  }

  Widget _buildBacktestingPage() {
    final result = backtestResult;
    final cacheKey = _candleCacheKey(selectedAsset, selectedTimeframe);
    final availableCandles =
        _backtestCandleCache[cacheKey] ?? _candleCache[cacheKey] ?? liveCandles;
    final availableDates =
        availableCandles
            .map((c) => DateTime.tryParse((c['datetime'] ?? '').toString()))
            .whereType<DateTime>()
            .toList()
          ..sort();

    final historyStart = availableDates.isEmpty
        ? null
        : DateTime(
            availableDates.first.year,
            availableDates.first.month,
            availableDates.first.day,
          );
    final historyEnd = availableDates.isEmpty
        ? null
        : DateTime(
            availableDates.last.year,
            availableDates.last.month,
            availableDates.last.day,
          );

    String dateLabel(DateTime? date) => date == null
        ? 'All available'
        : date.toIso8601String().substring(0, 10);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "BACKTESTING DASHBOARD",
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: isBacktesting ? null : _runBacktest,
              icon: const Icon(Icons.play_arrow),
              label: Text(isBacktesting ? "Running..." : "RUN BACKTEST"),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            "BACKTEST DATE RANGE",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          if (historyStart != null && historyEnd != null) ...[
            Text(
              "Available history: ${dateLabel(historyStart)} to ${dateLabel(historyEnd)}",
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: isBacktesting
                        ? null
                        : () => _pickBacktestDate(
                            isStart: true,
                            firstDate: historyStart,
                            lastDate: historyEnd,
                          ),
                    child: Text("Start: ${dateLabel(backtestStartDate)}"),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: isBacktesting
                        ? null
                        : () => _pickBacktestDate(
                            isStart: false,
                            firstDate: historyStart,
                            lastDate: historyEnd,
                          ),
                    child: Text("End: ${dateLabel(backtestEndDate)}"),
                  ),
                ),
              ],
            ),
            TextButton(
              onPressed: isBacktesting
                  ? null
                  : () => setState(() {
                      backtestStartDate = null;
                      backtestEndDate = null;
                      backtestResult = null;
                    }),
              child: const Text("CLEAR DATE FILTER"),
            ),
          ] else
            const Text(
              "Load market candles to select a date range.",
              style: TextStyle(color: Colors.orangeAccent),
            ),
          const SizedBox(height: 16),
          const Text(
            "TRANSACTION COST SETTINGS",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            "Asset: $selectedAsset | Values are in price units, not pips.",
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey("spread_$selectedAsset"),
                  initialValue: (backtestSpreadByAsset[selectedAsset] ?? 0)
                      .toString(),
                  enabled: !isBacktesting,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: "Spread",
                    helperText: "Full spread",
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    final parsed = double.tryParse(value.trim());
                    if (value.trim().isEmpty) {
                      backtestSpreadByAsset[selectedAsset] = 0;
                    } else if (parsed != null &&
                        parsed.isFinite &&
                        parsed >= 0) {
                      backtestSpreadByAsset[selectedAsset] = parsed;
                    } else {
                      backtestSpreadByAsset[selectedAsset] = double.nan;
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  key: ValueKey("slippage_$selectedAsset"),
                  initialValue: (backtestSlippageByAsset[selectedAsset] ?? 0)
                      .toString(),
                  enabled: !isBacktesting,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: "Slippage",
                    helperText: "Per execution",
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    final parsed = double.tryParse(value.trim());
                    if (value.trim().isEmpty) {
                      backtestSlippageByAsset[selectedAsset] = 0;
                    } else if (parsed != null &&
                        parsed.isFinite &&
                        parsed >= 0) {
                      backtestSlippageByAsset[selectedAsset] = parsed;
                    } else {
                      backtestSlippageByAsset[selectedAsset] = double.nan;
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            "Note: Twelve Data candles are used as a mid-price approximation, not actual Exness bid/ask execution prices.",
            style: TextStyle(color: Colors.orangeAccent, fontSize: 11),
          ),
          if (backtestMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                backtestMessage!,
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            ),
          if (result != null) ...[
            const SizedBox(height: 16),
            _backtestMetric("Asset", backtestAsset ?? "--"),
            _backtestMetric("Timeframe", backtestTimeframe ?? "--"),
            _backtestMetric("Candles Used", "$backtestCandleCount"),
            const SizedBox(height: 20),
            const Text(
              "PERFORMANCE SUMMARY",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.8,
              children: [
                _backtestMetricTile(
                  "WIN RATE",
                  "${result.winRate.toStringAsFixed(2)}%",
                  valueColor: const Color(0xFF00C853),
                ),
                _backtestMetricTile(
                  "NET PROFIT",
                  "${result.netProfitPercent.toStringAsFixed(2)}%",
                  valueColor: result.netProfitPercent >= 0
                      ? const Color(0xFF00C853)
                      : Colors.redAccent,
                ),
                _backtestMetricTile("TOTAL TRADES", "${result.totalTrades}"),
                _backtestMetricTile(
                  "MAX DRAWDOWN (PP)",
                  "${result.maxDrawdownPercent.toStringAsFixed(2)}%",
                  valueColor: Colors.orangeAccent,
                ),
              ],
            ),
            const SizedBox(height: 16),
            _backtestMetric(
              "Peak Equity (cumulative)",
              "${result.peakEquityPercent.toStringAsFixed(2)}%",
            ),
            _backtestMetric(
              "Current Drawdown (pp)",
              "${result.currentDrawdownPercent.toStringAsFixed(2)} pp",
            ),
            _backtestMetric(
              "Drawdown Recovery",
              result.drawdownRecovered ? "RECOVERED" : "BELOW PEAK",
            ),
            const SizedBox(height: 8),
            _backtestMetric("Wins", "${result.wins}"),
            _backtestMetric("Losses", "${result.losses}"),
            _backtestMetric(
              "Profit Factor",
              result.profitFactor.isNaN
                  ? "N/A"
                  : result.profitFactor.isInfinite
                  ? "∞"
                  : result.profitFactor.toStringAsFixed(2),
            ),
            _backtestMetric(
              "Average Win",
              "${result.averageWinPercent.toStringAsFixed(2)}%",
            ),
            _backtestMetric(
              "Average Loss",
              "${result.averageLossPercent.toStringAsFixed(2)}%",
            ),
            _backtestMetric(
              "Average Return / Trade",
              "${(result.totalTrades == 0 ? 0.0 : result.netProfitPercent / result.totalTrades).toStringAsFixed(2)}%",
            ),
            _backtestMetric(
              "Max Consecutive Wins",
              "${result.maxConsecutiveWins}",
            ),
            _backtestMetric(
              "Max Consecutive Losses",
              "${result.maxConsecutiveLosses}",
            ),
            const SizedBox(height: 20),
            const Text(
              "EQUITY CURVE",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            Container(
              height: 190,
              width: double.infinity,
              decoration: _boxDecoration(),
              padding: const EdgeInsets.all(8),
              child: CustomPaint(
                painter: EquityCurvePainter(result.equityCurvePercent),
                child: const SizedBox.expand(),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              "TRADE HISTORY",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            if (result.trades.isEmpty)
              const Text(
                "No completed trades found.",
                style: TextStyle(color: Colors.white54),
              )
            else
              ...result.trades.map(_backtestTradeCard),
            const SizedBox(height: 12),
            const Text(
              "Note: Net Profit is the sum of individual trade percentages, "
              "not compounded account return. Open trades are excluded.",
              style: TextStyle(color: Colors.white54, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _backtestMetricTile(
    String label,
    String value, {
    Color valueColor = Colors.white,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _boxDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _backtestTradeCard(BacktestTrade trade) {
    return Card(
      color: const Color(0xFF101923),
      child: ListTile(
        title: Text("${trade.direction} - ${trade.result ?? "OPEN"}"),
        subtitle: Text(
          "Entry: ${trade.entryPrice} | SL: ${trade.stopLoss} | TP: ${trade.takeProfit}\nExit: ${trade.exitPrice ?? "--"}\nCalculation Method: ${trade.riskCalculationMethod}",
        ),
        trailing: Text("${trade.profitPercent?.toStringAsFixed(2) ?? "--"}%"),
      ),
    );
  }

  Widget _backtestMetric(String label, String value) {
    return Card(
      color: const Color(0xFF101923),
      child: ListTile(title: Text(label), trailing: Text(value)),
    );
  }

  BoxDecoration _boxDecoration() {
    return BoxDecoration(
      color: const Color(0xFF101923),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF1D2A3A)),
    );
  }
}

class CandleChartPainter extends CustomPainter {
  final List<Map<String, dynamic>> candles;
  final List<FairValueGap> fvgGaps;
  final List<OrderBlock> orderBlocks;
  final String asset;

  CandleChartPainter({
    required this.asset,
    required this.candles,
    required this.fvgGaps,
    required this.orderBlocks,
  });
  final List<double> prices = [
    2640,
    2643,
    2641,
    2647,
    2645,
    2650,
    2648,
    2654,
    2651,
    2657,
    2655,
    2660,
    2658,
    2663,
    2661,
    2666,
    2664,
    2670,
    2668,
    2674,
    2671,
    2677,
    2675,
    2680,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 60 || size.height <= 40) {
      return;
    }
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;

    final candlePaint = Paint()..style = PaintingStyle.fill;

    final double chartWidth = size.width;
    final double chartHeight = size.height;

    const double leftPadding = 8;
    const double rightPadding = 45;
    final List<Map<String, dynamic>> chartCandles = [];
    final chartSourceIndices = <int>[];

    for (
      int sourceIndex = candles.length - 1;
      sourceIndex >= 0;
      sourceIndex--
    ) {
      final candle = candles[sourceIndex];
      final double close =
          double.tryParse(candle["close"]?.toString() ?? "") ?? 0;
      if (close <= 0) continue;

      final double open =
          double.tryParse(candle["open"]?.toString() ?? "") ?? close;
      final double rawHigh =
          double.tryParse(candle["high"]?.toString() ?? "") ??
          math.max(open, close);
      final double rawLow =
          double.tryParse(candle["low"]?.toString() ?? "") ??
          math.min(open, close);

      chartCandles.add({
        "open": open,
        "close": close,
        "high": math.max(rawHigh, math.max(open, close)),
        "low": math.min(rawLow, math.min(open, close)),
      });
      chartSourceIndices.add(sourceIndex);
    }

    if (chartCandles.isEmpty) {
      for (int i = 0; i < prices.length; i++) {
        final double close = prices[i];
        final double open = i == 0 ? close : prices[i - 1];
        chartCandles.add({
          "open": open,
          "close": close,
          "high": math.max(open, close),
          "low": math.min(open, close),
        });
      }
    }

    final List<double> chartPrices = chartCandles
        .map((c) => c["close"] as double)
        .toList();

    const double topPadding = 12;
    const double bottomPadding = 22;

    final double usableWidth = chartWidth - leftPadding - rightPadding;
    final double usableHeight = chartHeight - topPadding - bottomPadding;

    double minPrice = chartCandles
        .map((c) => c["low"] as double)
        .reduce(math.min);
    double maxPrice = chartCandles
        .map((c) => c["high"] as double)
        .reduce(math.max);

    final double range = maxPrice - minPrice;

    minPrice -= range * 0.18;
    maxPrice += range * 0.18;

    final double priceRange = maxPrice - minPrice;

    for (int i = 0; i <= 5; i++) {
      final double y = topPadding + usableHeight * i / 5;

      canvas.drawLine(
        Offset(leftPadding, y),
        Offset(chartWidth - rightPadding, y),
        gridPaint,
      );

      final double price = maxPrice - priceRange * i / 5;

      final textPainter = TextPainter(
        text: TextSpan(
          text: price.toStringAsFixed(priceDecimals(asset)),
          style: const TextStyle(color: Colors.white38, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      );

      textPainter.layout();

      textPainter.paint(
        canvas,
        Offset(chartWidth - rightPadding + 6, y - textPainter.height / 2),
      );
    }

    for (int i = 0; i <= 6; i++) {
      final double x = leftPadding + usableWidth * i / 6;

      canvas.drawLine(
        Offset(x, topPadding),
        Offset(x, chartHeight - bottomPadding),
        gridPaint,
      );
    }

    final double candleStep = usableWidth / chartPrices.length;

    final double candleWidth = candleStep * 0.58;

    double priceToY(double price) {
      return topPadding + (maxPrice - price) / priceRange * usableHeight;
    }

    for (final gap in fvgGaps.where((g) => !g.filled)) {
      final top = priceToY(gap.top);
      final bottom = priceToY(gap.bottom);
      final paint = Paint()
        ..color = (gap.direction == "BULLISH" ? Colors.green : Colors.red)
            .withValues(alpha: 0.16)
        ..style = PaintingStyle.fill;
      canvas.drawRect(
        Rect.fromLTRB(leftPadding, top, chartWidth - rightPadding, bottom),
        paint,
      );
      final label = TextPainter(
        text: TextSpan(
          text: gap.direction == "BULLISH" ? "BULLISH FVG" : "BEARISH FVG",
          style: TextStyle(
            color: gap.direction == "BULLISH"
                ? Colors.greenAccent
                : Colors.redAccent,
            fontSize: 9,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(leftPadding + 4, top + 2));
    }

    for (final block in orderBlocks.where(
      (b) => !b.filled && !b.invalidated && b.confirmed,
    )) {
      final chartIndex = chartSourceIndices.indexOf(block.sourceIndex);
      if (chartIndex < 0) continue;
      final zoneLeft = leftPadding + candleStep * chartIndex;
      final top = priceToY(block.top);
      final bottom = priceToY(block.bottom);
      final isBullish = block.direction == "BULLISH";
      final statusLabel = block.mitigated ? "MITIGATED" : "FRESH";
      final paint = Paint()
        ..color = (isBullish ? Colors.green : Colors.red).withValues(
          alpha: block.mitigated ? 0.12 : 0.24,
        )
        ..style = PaintingStyle.fill;
      canvas.drawRect(
        Rect.fromLTRB(zoneLeft, top, chartWidth - rightPadding, bottom),
        paint,
      );
      final label = TextPainter(
        text: TextSpan(
          text: "$statusLabel ${isBullish ? "BULLISH" : "BEARISH"} OB",
          style: TextStyle(
            color: isBullish ? Colors.greenAccent : Colors.redAccent,
            fontSize: 9,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(zoneLeft + 4, top + 2));
    }

    for (int i = 0; i < chartPrices.length; i++) {
      final double close = chartPrices[i];

      final candle = chartCandles[i];
      final double open =
          double.tryParse(candle["open"]?.toString() ?? "") ?? close;
      final double high =
          double.tryParse(candle["high"]?.toString() ?? "") ??
          math.max(open, close);
      final double low =
          double.tryParse(candle["low"]?.toString() ?? "") ??
          math.min(open, close);

      final double x = leftPadding + candleStep * i + candleStep / 2;

      final double openY = priceToY(open);
      final double closeY = priceToY(close);
      final double highY = priceToY(high);
      final double lowY = priceToY(low);

      final bool bullish = close >= open;

      candlePaint.color = bullish
          ? const Color(0xFF00C853)
          : const Color(0xFFFF5252);

      canvas.drawLine(Offset(x, highY), Offset(x, lowY), candlePaint);

      final double bodyTop = math.min(openY, closeY);

      final double bodyBottom = math.max(openY, closeY);

      final double bodyHeight = math.max(2, bodyBottom - bodyTop);

      final Rect rect = Rect.fromLTWH(
        x - candleWidth / 2,
        bodyTop,
        candleWidth,
        bodyHeight,
      );

      canvas.drawRect(rect, candlePaint);
    }

    final linePaint = Paint()
      ..color = const Color(0xFF00E676)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final Path path = Path();

    for (int i = 0; i < chartPrices.length; i++) {
      final double x = leftPadding + candleStep * i + candleStep / 2;

      final double y = priceToY(chartPrices[i]);

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, linePaint);

    final double currentPrice = chartPrices.last;
    final double currentY = priceToY(currentPrice);

    final markerPaint = Paint()
      ..color = const Color(0xFF00E676)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    canvas.drawLine(
      Offset(leftPadding, currentY),
      Offset(chartWidth - rightPadding, currentY),
      markerPaint,
    );

    final TextPainter currentText = TextPainter(
      text: TextSpan(
        text: currentPrice.toStringAsFixed(priceDecimals(asset)),
        style: const TextStyle(
          color: Color(0xFF00E676),
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    );

    currentText.layout();

    currentText.paint(
      canvas,
      Offset(chartWidth - rightPadding + 5, currentY - currentText.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant CandleChartPainter oldDelegate) {
    return true;
  }
}

class EquityCurvePainter extends CustomPainter {
  final List<double> values;

  EquityCurvePainter(this.values);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;

    const padding = 28.0;
    final chartWidth = size.width - padding * 2;
    final chartHeight = size.height - padding * 2;

    final minValue = math.min(0.0, values.reduce(math.min)).toDouble();
    final maxValue = math.max(0.0, values.reduce(math.max)).toDouble();
    final range = math.max(maxValue - minValue, 1.0);

    double xAt(int i) => padding + chartWidth * i / (values.length - 1);

    double yAt(double value) =>
        padding + chartHeight * (maxValue - value) / range;

    final gridPaint = Paint()
      ..color = const Color(0xFF263445)
      ..strokeWidth = 1;

    for (int i = 0; i < 4; i++) {
      final y = padding + chartHeight * i / 3;
      canvas.drawLine(
        Offset(padding, y),
        Offset(size.width - padding, y),
        gridPaint,
      );
    }

    final zeroY = yAt(0);
    canvas.drawLine(
      Offset(padding, zeroY),
      Offset(size.width - padding, zeroY),
      Paint()
        ..color = Colors.white54
        ..strokeWidth = 1.2,
    );

    final path = Path();
    for (int i = 0; i < values.length; i++) {
      final point = Offset(xAt(i), yAt(values[i]));
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }

    final lineColor = values.last >= 0
        ? const Color(0xFF00E676)
        : const Color(0xFFFF5252);

    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    final highIndex = values.indexOf(values.reduce(math.max));
    final lowIndex = values.indexOf(values.reduce(math.min));

    void drawMarker(int index, Color color) {
      canvas.drawCircle(
        Offset(xAt(index), yAt(values[index])),
        4,
        Paint()..color = color,
      );
    }

    drawMarker(0, Colors.white);
    drawMarker(values.length - 1, lineColor);
    drawMarker(highIndex, const Color(0xFF00E676));
    drawMarker(lowIndex, const Color(0xFFFF5252));

    void drawLabel(String text, Offset position, Color color) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: chartWidth);

      final x = position.dx
          .clamp(padding, size.width - padding - painter.width)
          .toDouble();
      final y = position.dy.clamp(0.0, size.height - painter.height).toDouble();

      painter.paint(canvas, Offset(x, y));
    }

    drawLabel("START", Offset(xAt(0), yAt(values.first) - 15), Colors.white70);
    drawLabel(
      "END",
      Offset(xAt(values.length - 1) - 20, yAt(values.last) - 15),
      lineColor,
    );
    drawLabel(
      "HIGH ${values[highIndex].toStringAsFixed(2)}%",
      Offset(xAt(highIndex), yAt(values[highIndex]) - 15),
      const Color(0xFF00E676),
    );
    drawLabel(
      "LOW ${values[lowIndex].toStringAsFixed(2)}%",
      Offset(xAt(lowIndex), yAt(values[lowIndex]) + 5),
      const Color(0xFFFF5252),
    );
  }

  @override
  bool shouldRepaint(covariant EquityCurvePainter oldDelegate) => true;
}
