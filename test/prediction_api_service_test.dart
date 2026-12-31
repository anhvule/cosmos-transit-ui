import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cosmictransit/services/api_exception.dart';
import 'package:cosmictransit/services/prediction_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _request = PredictionRequest(
  name: 'Test Reader',
  birthDate: '2000-01-02',
  birthTime: '03:04',
  latitude: 1.5,
  longitude: 2.5,
  timezone: 7,
  transitDate: '2026-01-01',
);

/// Every call the service offers, so the shared rules are checked on each.
final Map<String, Future<Object?> Function()> _calls = {
  'area': () => PredictionApiService.fetch(PredictionArea.career, _request),
  'investment weekly': () => PredictionApiService.fetchInvestmentWeekly(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      weekStart: '2026-01-05'),
  'investment monthly': () => PredictionApiService.fetchInvestmentMonthly(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      month: '2026-01'),
  'caution dates': () => PredictionApiService.fetchCautionDates(year: 2026),
  'dasha range': () => PredictionApiService.fetchDashaRange(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      fromDate: '2026-01-01',
      toDate: '2026-12-31'),
  'dasha': () => PredictionApiService.fetchDasha(_request),
  'yearly summary': () => PredictionApiService.fetchYearlySummary(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      year: 2026),
  'mind energy': () => PredictionApiService.fetchMindEnergyMonthly(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      month: '2026-01'),
  'monthly prediction': () => PredictionApiService.fetchMonthlyPrediction(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone,
      year: 2026),
  'wealth': () => PredictionApiService.fetchWealthAnalysis(
      name: _request.name,
      birthDate: _request.birthDate,
      birthTime: _request.birthTime,
      latitude: _request.latitude,
      longitude: _request.longitude,
      timezone: _request.timezone),
  'essence cycle': () => PredictionApiService.fetchEssenceCycle(
      fullName: _request.name, dob: _request.birthDate, startYear: 2026),
  'market signal': () =>
      PredictionApiService.fetchMarketSignalWeekly(weekStart: '2026-01-05'),
  'old favourites': () => PredictionApiService.listFavourites('key'),
};

/// Counts sends and answers each with [answer].
int _sends = 0;
void _answer(FutureOr<http.Response> Function() answer) {
  _sends = 0;
  PredictionApiService.clientFactory = () => MockClient((_) async {
        _sends++;
        return answer();
      });
}

class _ClosableClient extends http.BaseClient {
  _ClosableClient(http.Response Function() answer)
      : _inner = MockClient((_) async => answer());
  final http.Client _inner;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);

  @override
  void close() => closed = true;
}

Future<Object> _errorOf(Future<Object?> Function() call) async {
  try {
    await call();
  } catch (e) {
    return e;
  }
  fail('expected the call to fail');
}

void _expectFailure(Object error, ApiFailure failure) {
  expect(error, isA<ApiException>());
  expect((error as ApiException).failure, failure);
  expect(error.toString(), failure.message);
  expect(plainErrorMessage(error), failure.message);
}

void main() {
  setUp(() async {
    await Hive.openBox<String>('cache', bytes: Uint8List(0));
  });

  tearDown(() async {
    PredictionApiService.clientFactory = http.Client.new;
    await Hive.close();
  });

  test('messages are plain sentences', () {
    expect(ApiFailure.busy.message,
        'The server is busy. Please try again in a minute.');
    expect(ApiFailure.dailyLimit.message, contains('try again tomorrow'));
    final seen = <String>{};
    for (final f in ApiFailure.values) {
      expect(seen.add(f.message), isTrue, reason: '$f repeats a message');
      expect(f.message, endsWith('.'));
      expect(f.message, isNot(matches(RegExp(r'Exception|http|[0-9{}<>]'))));
    }
  });

  test('an error that is not from the API gets a general sentence', () {
    for (final e in [
      HiveError('Box not found. /private/path'),
      Exception('raw text'),
      StateError('raw text'),
    ]) {
      expect(plainErrorMessage(e), 'Something went wrong. Please try again.');
    }
  });

  const statuses = {
    400: ApiFailure.notAccepted,
    404: ApiFailure.server,
    429: ApiFailure.dailyLimit,
    500: ApiFailure.server,
    502: ApiFailure.server,
    503: ApiFailure.busy,
  };
  statuses.forEach((status, failure) {
    test('$status becomes ${failure.name} and is never sent again', () async {
      for (final call in _calls.entries) {
        _answer(() => http.Response(
            '{"error":"raw body for Test Reader 2000-01-02"}', status));
        _expectFailure(await _errorOf(call.value), failure);
        expect(_sends, 1, reason: call.key);
      }
    });
  });

  test('a failed connection is tried once more, then reported', () async {
    final failures = [
      () => const SocketException('Failed host lookup: secret.host'),
      () => http.ClientException('Connection closed', Uri.parse('https://x.y')),
    ];
    for (final make in failures) {
      for (final call in _calls.entries) {
        _answer(() => throw make());
        _expectFailure(await _errorOf(call.value), ApiFailure.noConnection);
        expect(_sends, 2, reason: call.key);
      }
    }
  });

  test('the second try can succeed', () async {
    _answer(() => _sends == 1
        ? throw const SocketException('reset')
        : http.Response('{"date":"2026-01-01"}', 200));
    final reading =
        await PredictionApiService.fetch(PredictionArea.career, _request);
    expect(reading.date, '2026-01-01');
    expect(_sends, 2);
  });

  test('a busy answer to the second try is final', () async {
    _answer(() => _sends == 1
        ? throw const SocketException('reset')
        : http.Response('', 503));
    _expectFailure(await _errorOf(_calls['area']!), ApiFailure.busy);
    expect(_sends, 2);
  });

  test('a connection lost after the status arrived is not tried again',
      () async {
    var sends = 0;
    PredictionApiService.clientFactory =
        () => MockClient.streaming((_, _) async {
              sends++;
              return http.StreamedResponse(
                  Stream.error(http.ClientException('cut off')), 200);
            });
    _expectFailure(await _errorOf(_calls['area']!), ApiFailure.noConnection);
    expect(sends, 1);
  });

  test('a failed TLS handshake is reported without another try', () async {
    _answer(() => throw const HandshakeException('CERTIFICATE_VERIFY_FAILED'));
    _expectFailure(await _errorOf(_calls['area']!), ApiFailure.noConnection);
    expect(_sends, 1);
  });

  test('an answer that is not the expected JSON is unreadable', () async {
    for (final body in ['<html>oops</html>', '"text"', '']) {
      for (final call in _calls.entries) {
        _answer(() => http.Response(body, 200));
        _expectFailure(await _errorOf(call.value), ApiFailure.unreadable);
        expect(_sends, 1, reason: call.key);
      }
    }
  });

  test('JSON the model cannot parse is unreadable', () async {
    _answer(() => http.Response('{"mahadasha":"wrong"}', 200));
    _expectFailure(await _errorOf(_calls['dasha']!), ApiFailure.unreadable);
  });

  for (final call in _calls.entries) {
    testWidgets('${call.key} waits for a cold start, then times out once',
        (tester) async {
      _answer(() => Completer<http.Response>().future);
      Object? error;
      unawaited(_errorOf(call.value).then((e) => error = e));

      final atLeast = call.key == 'investment monthly' ? 240 : 90;
      await tester.pump(Duration(seconds: atLeast - 1));
      expect(error, isNull);

      await tester.pump(const Duration(seconds: 60));
      expect(error, isNotNull);
      _expectFailure(error!, ApiFailure.timeout);

      await tester.pump(const Duration(minutes: 10));
      expect(_sends, 1);
    });
  }

  test('a cached answer is reused until a forced refresh', () async {
    _answer(() => http.Response('{"date":"day $_sends"}', 200));
    Future<String> date({bool force = false}) async =>
        (await PredictionApiService.fetch(PredictionArea.career, _request,
                forceRefresh: force))
            .date;

    expect(PredictionApiService.cached(PredictionArea.career, _request), isNull);
    expect(await date(), 'day 1');
    expect(await date(), 'day 1');
    expect(PredictionApiService.cached(PredictionArea.career, _request)!.date,
        'day 1');
    expect(await date(force: true), 'day 2');
    expect(_sends, 2);
  });

  test('calls reuse their cached answers', () async {
    const period = {
      'planet': 'Sun',
      'startDate': '2026-01-01',
      'endDate': '2026-02-01',
    };
    for (final call in _calls.entries) {
      // Never cached, and three whose models need a full answer to parse.
      if (const {
        'old favourites',
        'yearly summary',
        'monthly prediction',
        'wealth',
      }.contains(call.key)) {
        continue;
      }
      _answer(() => http.Response(
          jsonEncode({
            'nakshatra': <String, dynamic>{},
            'mahadasha': period,
            'antardasha': period,
            'pratyantardasha': period,
            'sookshmadasha': period,
          }),
          200));
      await call.value();
      await call.value();
      expect(_sends, 1, reason: call.key);
    }
  });

  test('an answer that cannot be parsed is not cached', () async {
    _answer(() => http.Response(
        _sends == 1 ? '{"aspects":{"a":1}}' : '{"date":"2026-01-01"}', 200));
    _expectFailure(await _errorOf(_calls['area']!), ApiFailure.unreadable);
    final reading =
        await PredictionApiService.fetch(PredictionArea.career, _request);
    expect(reading.date, '2026-01-01');
  });

  test('every client is closed, whatever the answer', () async {
    for (final answer in <http.Response Function()>[
      () => http.Response('{}', 200),
      () => http.Response('', 503),
      () => throw const SocketException('reset'),
    ]) {
      final clients = <_ClosableClient>[];
      PredictionApiService.clientFactory = () {
        final client = _ClosableClient(answer);
        clients.add(client);
        return client;
      };
      await PredictionApiService.fetch(PredictionArea.career, _request,
              forceRefresh: true)
          .then<void>((_) {}, onError: (_) {});
      expect(clients, isNotEmpty);
      expect(clients.every((c) => c.closed), isTrue);
    }
  });

  test('the request is the one http.post would send', () async {
    final sent = <http.Request>[];
    http.Client client() => MockClient((r) async {
          sent.add(r);
          return http.Response('{}', 200);
        });
    PredictionApiService.clientFactory = client;
    await PredictionApiService.fetch(PredictionArea.food, _request);
    await client().post(sent.first.url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(_request.toJson()));

    final [ours, plain] = sent;
    expect(ours.url.path, '/api/food');
    expect(ours.method, plain.method);
    expect(ours.headers, plain.headers);
    expect(ours.bodyBytes, plain.bodyBytes);
  });
}
