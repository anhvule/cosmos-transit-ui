import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/prediction_reading.dart';
import '../models/investment_forecast.dart';
import '../models/dasha_reading.dart';
import '../models/essence_cycle.dart';
import '../models/yearly_summary.dart';
import '../models/monthly_prediction.dart';
import '../models/wealth_analysis.dart';
import '../models/favourite.dart';
import '../models/market_signal.dart';
import '../models/mind_energy.dart';
import 'api_cache_service.dart';
import 'api_exception.dart';

class PredictionRequest {
  final String name;
  final String birthDate; // YYYY-MM-DD
  final String birthTime; // HH:mm
  final double latitude;
  final double longitude;
  // Numeric UTC offset in hours, e.g. 7 for Vietnam, -5 for US Eastern.
  // The backend resolver maps this to an IANA fixed-offset zone before
  // running the chart calculation.
  final int timezone;
  final String transitDate; // YYYY-MM-DD

  const PredictionRequest({
    required this.name,
    required this.birthDate,
    required this.birthTime,
    required this.latitude,
    required this.longitude,
    required this.timezone,
    required this.transitDate,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'birthDate': birthDate,
        'birthTime': birthTime,
        'latitude': latitude,
        'longitude': longitude,
        'timezone': timezone,
        'transitDate': transitDate,
      };
}

/// Non-investment prediction topics surfaced on the Predictions screen.
/// Investment / gain / loss were removed because the dasha-only model
/// is empirically uncalibrated for capital-deployment guidance — those
/// concerns are now centralized on the dedicated Vimshottari Dasha
/// screen with its accuracy banner.
enum PredictionArea {
  career,
  relationship,
  advice,
  food,
}

extension PredictionAreaLabel on PredictionArea {
  String get label {
    switch (this) {
      case PredictionArea.career:
        return 'Career';
      case PredictionArea.relationship:
        return 'Relationship';
      case PredictionArea.advice:
        return 'Advice';
      case PredictionArea.food:
        return 'Food';
    }
  }

  String get path {
    switch (this) {
      case PredictionArea.career:
        return 'career';
      case PredictionArea.relationship:
        return 'relationship';
      case PredictionArea.advice:
        return 'advice';
      case PredictionArea.food:
        return 'food';
    }
  }
}

class PredictionApiService {
  static const String _baseUrl = 'https://cosmictransit-api.onrender.com';

  /// Last raw response body the essence-cycle endpoint returned (or last
  /// cached body it served). Exposed solely for the in-app debug overlay
  /// — never read by production code paths.
  static String? lastEssenceCycleRawBody;
  static String? lastEssenceCycleSource; // 'cache' | 'network'

  /// Makes the client for each request. Tests swap in a MockClient.
  @visibleForTesting
  static http.Client Function() clientFactory = http.Client.new;

  /// Long enough for the host to wake up (30-60 s) plus a full queue of 15
  /// readings at about 3 s each.
  static const Duration _defaultTimeout = Duration(seconds: 120);

  /// Sends one request and returns the body of a 200 answer. Every failure
  /// is an [ApiException].
  ///
  /// Sends again, once, only when the connection failed before any answer.
  /// After a timeout or an HTTP status the server may already have queued
  /// the reading, so a second send would queue it twice.
  static Future<String> _send(
    http.Request Function() buildRequest, {
    Duration timeout = _defaultTimeout,
  }) async {
    for (var canRetry = true;; canRetry = false) {
      // A fresh client per send: closing it drops the connection, which
      // gives up our place in the server's queue after a timeout.
      final client = clientFactory();
      var answered = false;
      Future<http.Response> exchange() async {
        final streamed = await client.send(buildRequest());
        answered = true;
        return http.Response.fromStream(streamed);
      }

      try {
        final response = await exchange().timeout(timeout);
        if (response.statusCode != 200) {
          throw ApiException.fromStatus(response.statusCode);
        }
        return _readable(() => response.body);
      } on TimeoutException {
        throw const ApiException(ApiFailure.timeout);
      } on http.ClientException {
        if (canRetry && !answered) continue;
        throw const ApiException(ApiFailure.noConnection);
      } on SocketException {
        if (canRetry && !answered) continue;
        throw const ApiException(ApiFailure.noConnection);
      } on IOException {
        // e.g. a failed TLS handshake.
        throw const ApiException(ApiFailure.noConnection);
      } finally {
        client.close();
      }
    }
  }

  /// POSTs [body] to an endpoint and returns the decoded JSON object.
  /// [onRawBody] sees the response text before it is decoded.
  static Future<Map<String, dynamic>> _post(
    String endpoint,
    Map<String, dynamic> body, {
    Duration timeout = _defaultTimeout,
    void Function(String raw)? onRawBody,
  }) async {
    final raw = await _send(
      () => http.Request('POST', Uri.parse('$_baseUrl/api/$endpoint'))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body),
      timeout: timeout,
    );
    onRawBody?.call(raw);
    return _readable(() => jsonDecode(raw) as Map<String, dynamic>);
  }

  // The calls below parse an answer before caching it, so one that can't be
  // read is asked for again on Retry instead of failing until the cache expires.

  /// Runs [parse], turning anything it throws on an unexpected payload into
  /// an [ApiException].
  static T _readable<T>(T Function() parse) {
    try {
      return parse();
    } catch (_) {
      throw const ApiException(ApiFailure.unreadable);
    }
  }

  /// The cached reading [fetch] would return without the network, or null.
  static PredictionReading? cached(
      PredictionArea area, PredictionRequest request) {
    final cached = ApiCacheService.read(area.path, request.toJson());
    if (cached == null) return null;
    return _readable(() => PredictionReading.fromJson(cached));
  }

  /// The cached reading [fetchDasha] would return without the network, or
  /// null.
  static DashaReading? cachedDasha(PredictionRequest request) {
    final cached = ApiCacheService.read('dasha', request.toJson());
    if (cached == null) return null;
    return _readable(() => DashaReading.fromJson(cached));
  }

  /// The cached month [fetchMindEnergyMonthly] would return without the
  /// network for the person in [request], or null.
  static MindEnergyMonth? cachedMindEnergyMonthly(
      PredictionRequest request, String month) {
    final body = {...request.toJson(), 'month': month}..remove('transitDate');
    return _cachedMindEnergy(_mindEnergyCacheBody(body));
  }

  // _schema 2: sub-period (pratyantardasha) + Saturn retrograde drivers.
  static Map<String, dynamic> _mindEnergyCacheBody(
          Map<String, dynamic> body) =>
      {...body, '_schema': 2};

  static MindEnergyMonth? _cachedMindEnergy(Map<String, dynamic> cacheBody) {
    final cached = ApiCacheService.read('mind-energy-monthly', cacheBody,
        scope: CacheScope.monthly);
    if (cached == null) return null;
    return _readable(() => MindEnergyMonth.fromJson(cached));
  }

  /// The cached week [fetchMarketSignalWeekly] would return without the
  /// network, or null.
  static WeeklyMarketSignal? cachedMarketSignalWeekly(String weekStart) {
    final cached = ApiCacheService.read(
        'market-signal-weekly', {'weekStart': weekStart},
        scope: CacheScope.weekly);
    if (cached == null) return null;
    return _readable(() => WeeklyMarketSignal.fromJson(cached));
  }

  static Future<PredictionReading> fetch(
    PredictionArea area,
    PredictionRequest request, {
    bool forceRefresh = false,
  }) async {
    final endpoint = area.path;
    final body = request.toJson();

    if (!forceRefresh) {
      final hit = cached(area, request);
      if (hit != null) return hit;
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => PredictionReading.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded);
    return reading;
  }

  /// Shared payload (excluding the period-specific field).
  ///
  /// `timezone` is a numeric UTC offset in hours (e.g. 7, -5). The backend
  /// accepts integers in the range [-12, 14]; fractional offsets are not
  /// supported yet.
  static Map<String, dynamic> _baseBody({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
  }) =>
      {
        'name': name,
        'birthDate': birthDate,
        'birthTime': birthTime,
        'latitude': latitude,
        'longitude': longitude,
        'timezone': timezone,
      };

  static Future<InvestmentForecast> fetchInvestmentWeekly({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required String weekStart, // YYYY-MM-DD
    bool forceRefresh = false,
  }) async {
    const endpoint = 'investment-weekly';
    final body = {
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'weekStart': weekStart,
    };

    if (!forceRefresh) {
      final cached = ApiCacheService.read(endpoint, body,
          scope: CacheScope.weekly);
      if (cached != null) {
        return _readable(() => InvestmentForecast.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => InvestmentForecast.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.weekly);
    return reading;
  }

  static Future<InvestmentForecast> fetchInvestmentMonthly({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required String month, // YYYY-MM
    bool forceRefresh = false,
  }) async {
    const endpoint = 'investment-monthly';
    final body = {
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'month': month,
    };

    if (!forceRefresh) {
      final cached = ApiCacheService.read(endpoint, body,
          scope: CacheScope.monthly);
      if (cached != null) {
        return _readable(() => InvestmentForecast.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body,
        timeout: const Duration(seconds: 240));
    final reading = _readable(() => InvestmentForecast.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  /// Fetch the year's CAUTION dasha windows across the three bundled
  /// celebrity profiles (Druckenmiller / Ackman / Soros). Used by the
  /// "Yearly Caution Forecast" section on the Vimshottari Dasha screen.
  ///
  /// `level` controls granularity:
  ///   - 'pratyantardasha' (default): ~50-100 day windows
  ///   - 'sookshmadasha': ~5-10 day windows (~10x more entries)
  static Future<CautionForecast> fetchCautionDates({
    required int year,
    String level = 'pratyantardasha',
    bool forceRefresh = false,
  }) async {
    const endpoint = 'caution-dates';
    final body = {'year': year, 'level': level};

    if (!forceRefresh) {
      final cached = ApiCacheService.read(endpoint, body);
      if (cached != null) {
        return _readable(() => CautionForecast.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => CautionForecast.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded);
    return reading;
  }

  /// Search every Vimshottari dasha period (MD/AD/PD/SD) overlapping
  /// [fromDate, toDate]. Each entry is tagged with favorable / reasons /
  /// warnings — same shape as /api/dasha. Backend caps the range at 10
  /// years; the UI defaults to ~1 year.
  static Future<DashaRange> fetchDashaRange({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required String fromDate,
    required String toDate,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'dasha-range';
    final body = <String, dynamic>{
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'fromDate': fromDate,
      'toDate': toDate,
    };

    if (!forceRefresh) {
      final cached = ApiCacheService.read(endpoint, body);
      if (cached != null) {
        return _readable(() => DashaRange.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => DashaRange.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded);
    return reading;
  }

  static Future<DashaReading> fetchDasha(
    PredictionRequest request, {
    bool forceRefresh = false,
  }) async {
    const endpoint = 'dasha';
    final body = request.toJson();

    if (!forceRefresh) {
      final hit = cachedDasha(request);
      if (hit != null) return hit;
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => DashaReading.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded);
    return reading;
  }

  /// Tajika annual summary — Combined effect of factors analysed.
  static Future<YearlySummary> fetchYearlySummary({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required int year,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'yearly-summary';
    final body = {
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'year': year,
    };

    if (!forceRefresh) {
      // Annual chart is fixed for a given (birth, year), so monthly cache
      // is more than enough.
      final cached =
          ApiCacheService.read(endpoint, body, scope: CacheScope.monthly);
      if (cached != null) {
        return _readable(() => YearlySummary.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => YearlySummary.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  /// Daily overthinking / vitality scores (0–100) for one calendar month.
  static Future<MindEnergyMonth> fetchMindEnergyMonthly({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required String month, // YYYY-MM
    bool forceRefresh = false,
  }) async {
    const endpoint = 'mind-energy-monthly';
    final body = {
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'month': month,
    };
    final cacheBody = _mindEnergyCacheBody(body);

    if (!forceRefresh) {
      final hit = _cachedMindEnergy(cacheBody);
      if (hit != null) return hit;
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => MindEnergyMonth.fromJson(decoded));
    await ApiCacheService.write(endpoint, cacheBody, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  /// Sun-transit monthly predictions for a Tajika year.
  static Future<MonthlyPrediction> fetchMonthlyPrediction({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    required int year,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'monthly-prediction';
    final body = {
      ..._baseBody(
        name: name,
        birthDate: birthDate,
        birthTime: birthTime,
        latitude: latitude,
        longitude: longitude,
        timezone: timezone,
      ),
      'year': year,
    };
    // Cache key carries a schema version so old flat-string `prediction`
    // payloads cached before the work/health/relationship/investment
    // restructuring are not reused (the new model parses them to empty).
    // Bump this whenever the response shape changes.
    final cacheBody = {...body, '_schema': 2};

    if (!forceRefresh) {
      final cached = ApiCacheService.read(endpoint, cacheBody,
          scope: CacheScope.monthly);
      if (cached != null) {
        return _readable(() => MonthlyPrediction.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => MonthlyPrediction.fromJson(decoded));
    await ApiCacheService.write(endpoint, cacheBody, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  /// Vedic wealth analysis from the natal chart — five-section report
  /// (lagna, nakshatra, house analysis, hora, yogas).
  static Future<WealthAnalysis> fetchWealthAnalysis({
    required String name,
    required String birthDate,
    required String birthTime,
    required double latitude,
    required double longitude,
    required int timezone,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'wealth-analysis';
    final body = _baseBody(
      name: name,
      birthDate: birthDate,
      birthTime: birthTime,
      latitude: latitude,
      longitude: longitude,
      timezone: timezone,
    );

    if (!forceRefresh) {
      // Natal chart never changes for a given (birth) — monthly cache scope
      // is more than sufficient.
      final cached =
          ApiCacheService.read(endpoint, body, scope: CacheScope.monthly);
      if (cached != null) {
        return _readable(() => WealthAnalysis.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => WealthAnalysis.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  static Future<EssenceCycle> fetchEssenceCycle({
    required String fullName,
    required String dob, // YYYY-MM-DD
    required int startYear,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'essence-cycle';
    final body = <String, dynamic>{
      'full_name': fullName,
      'dob': dob,
      'start_year': startYear,
    };

    if (!forceRefresh) {
      // Numerology data is fixed for a given (name, dob, start_year);
      // monthly scope is plenty without ever going stale visibly.
      final cached = ApiCacheService.read(endpoint, body,
          scope: CacheScope.monthly);
      if (cached != null) {
        lastEssenceCycleRawBody =
            const JsonEncoder.withIndent('  ').convert(cached);
        lastEssenceCycleSource = 'cache';
        return _readable(() => EssenceCycle.fromJson(cached));
      }
    }

    final decoded = await _post(endpoint, body, onRawBody: (raw) {
      lastEssenceCycleRawBody = raw;
      lastEssenceCycleSource = 'network';
    });
    final reading = _readable(() => EssenceCycle.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.monthly);
    return reading;
  }

  /// Fetch the weekly speculative-market signal aggregated across the
  /// bundled famous-investor charts (Druckenmiller / Ackman / Soros).
  /// Returns per-day verdicts (favourable / cautious / normal) plus the
  /// per-investor breakdown.
  ///
  /// [weekStart] must be the YYYY-MM-DD of the week's Monday — the backend
  /// returns the next 7 days inclusive.
  static Future<WeeklyMarketSignal> fetchMarketSignalWeekly({
    required String weekStart,
    bool forceRefresh = false,
  }) async {
    const endpoint = 'market-signal-weekly';
    final body = <String, dynamic>{'weekStart': weekStart};

    if (!forceRefresh) {
      final hit = cachedMarketSignalWeekly(weekStart);
      if (hit != null) return hit;
    }

    final decoded = await _post(endpoint, body);
    final reading = _readable(() => WeeklyMarketSignal.fromJson(decoded));
    await ApiCacheService.write(endpoint, body, decoded,
        scope: CacheScope.weekly);
    return reading;
  }

  // ─── Favourites — legacy server copy, read once for the on-device import ──

  /// The favourites the server still holds for the given device key.
  /// Favourites now live on the device (FavouritesStore); this only feeds
  /// its one-time import.
  static Future<List<Favourite>> listFavourites(String userKey) async {
    final raw = await _send(() => http.Request(
        'GET',
        Uri.parse(
            '$_baseUrl/api/favourites?userKey=${Uri.encodeQueryComponent(userKey)}')));
    return _readable(() => Favourite.listFromJson(jsonDecode(raw) as List));
  }
}
