import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cosmictransit/models/user_profile.dart';
import 'package:cosmictransit/screens/daily_brief/daily_brief_screen.dart';
import 'package:cosmictransit/screens/predictions/predictions_screen.dart';
import 'package:cosmictransit/services/api_exception.dart';
import 'package:cosmictransit/services/prediction_api_service.dart';
import 'package:flutter/material.dart';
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
  transitDate: '2020-02-02', // not today: the brief must ignore it
);

Map<String, dynamic> _answers(String endpoint, String date) {
  Map<String, dynamic> period(String planet) => {
        'planet': planet,
        'startDate': '2026-01-01T12:00:00',
        'endDate': '2027-03-14T12:00:00',
      };
  switch (endpoint) {
    case 'dasha':
      return {
        'nakshatra': <String, dynamic>{},
        'mahadasha': period('Moon'),
        'antardasha': period('Mercury'),
        'pratyantardasha': period('Rahu'),
      };
    case 'career':
      return {
        'aspects': [
          {'description': 'Moon Transits the 7th House'}
        ]
      };
    case 'market-signal-weekly':
      return {
        'days': [
          {'date': '1999-01-01', 'verdict': 'favourable', 'summary': 'other'},
          {'date': date, 'verdict': 'cautious', 'summary': 'Take care.'},
        ]
      };
    default:
      return {
        'days': [
          {'date': '1999-01-01', 'focus': 11},
          {
            'date': date,
            'overthinking': 61.4,
            'vitality': 42,
            'focus': 53,
            'irritability': 34,
            'steadiness': 75
          },
        ]
      };
  }
}

void main() {
  late List<http.Request> sent;
  late DateTime now;
  FutureOr<http.Response> Function(String endpoint)? override;
  List<String> endpoints() => [for (final r in sent) r.url.pathSegments.last];
  String today() => now.toIso8601String().substring(0, 10);

  setUp(() async {
    await Hive.openBox<String>('cache', bytes: Uint8List(0));
    await Hive.openBox<UserProfile>('profile', bytes: Uint8List(0));
    sent = [];
    override = null;
    now = DateTime(2027, 1, 25, 9); // a Monday
    PredictionApiService.clientFactory = () => MockClient((r) async {
          sent.add(r);
          final endpoint = r.url.pathSegments.last;
          return await override?.call(endpoint) ??
              http.Response(jsonEncode(_answers(endpoint, today())), 200);
        });
  });

  tearDown(() async {
    PredictionApiService.clientFactory = http.Client.new;
    await Hive.close();
  });

  Future<void> open(WidgetTester tester,
      {Size size = const Size(390, 1600), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
        home: DailyBriefScreen(request: _request, now: () => now)));
    await tester.pumpAndSettle();
  }

  testWidgets('shows all four parts for today', (tester) async {
    await open(tester);

    expect(find.text('Monday 25 January'), findsOneWidget);
    expect(find.text('For Test Reader'), findsOneWidget);
    expect(find.text('Moon, until 14 Mar 2027'), findsOneWidget);
    expect(find.text('Rahu, until 14 Mar 2027'), findsOneWidget);
    expect(find.text('Moon Transits the 7th House'), findsOneWidget);
    expect(find.text('Cautious'), findsOneWidget);
    expect(find.text('Take care.'), findsOneWidget);
    for (final score in ['61', '42', '53', '34', '75']) {
      expect(find.text(score), findsOneWidget);
    }
    expect(find.text('Retry'), findsNothing);

    final bodies = [for (final r in sent) jsonDecode(r.body) as Map];
    expect(endpoints(),
        ['dasha', 'career', 'market-signal-weekly', 'mind-energy-monthly']);
    expect(bodies[0]['transitDate'], '2027-01-25');
    expect(bodies[1]['transitDate'], '2027-01-25');
    expect(bodies[2], {'weekStart': '2027-01-25'});
    expect(bodies[3]['month'], '2027-01');
  });

  testWidgets('sends one request at a time and shows parts as they arrive',
      (tester) async {
    final career = Completer<http.Response>();
    override = (e) async => e == 'career'
        ? await career.future
        : http.Response(jsonEncode(_answers(e, today())), 200);
    await open(tester);

    expect(endpoints(), ['dasha', 'career']);
    expect(find.text('Moon, until 14 Mar 2027'), findsOneWidget);
    expect(find.text('Loading…'), findsNWidgets(3));

    career.complete(http.Response('{}', 200));
    await tester.pumpAndSettle();
    expect(sent, hasLength(4));
    expect(find.text('No career transits today.'), findsOneWidget);
  });

  testWidgets('the market is closed at the weekend', (tester) async {
    now = DateTime(2027, 1, 31, 23, 59); // a Sunday, last day of the month
    await open(tester);
    expect(find.text('Closed for the weekend.'), findsOneWidget);
    expect(endpoints(), ['dasha', 'career', 'mind-energy-monthly']);
  });

  testWidgets('midweek asks for the week from its Monday', (tester) async {
    now = DateTime(2027, 1, 1, 12); // a Friday; its Monday is in 2026
    await open(tester);
    expect(jsonDecode(sent[2].body), {'weekStart': '2026-12-28'});
    expect(find.text('Cautious'), findsOneWidget);
  });

  testWidgets('one failed part leaves the rest; Retry asks only for it',
      (tester) async {
    override = (e) async => e == 'career'
        ? http.Response('raw text', 500)
        : http.Response(jsonEncode(_answers(e, today())), 200);
    await open(tester);
    expect(find.text(ApiFailure.server.message), findsOneWidget);
    expect(find.text('Cautious'), findsOneWidget);
    expect(sent, hasLength(4));

    override = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(endpoints().sublist(4), ['career']);
    expect(find.text('Moon Transits the 7th House'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a busy server stops the rest', (tester) async {
    override = (_) async => http.Response('raw text', 503);
    await open(tester);
    expect(endpoints(), ['dasha']);
    expect(find.text(ApiFailure.busy.message), findsNWidgets(4));
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('an answer without today is an error, not another day',
      (tester) async {
    override = (e) async =>
        http.Response(jsonEncode(_answers(e, '2027-01-24')), 200);
    await open(tester);
    expect(find.text(ApiFailure.unreadable.message), findsNWidgets(2));
    expect(find.text('Cautious'), findsNothing);
  });

  testWidgets('Retry asks again when the cached answer lacks today',
      (tester) async {
    override = (e) async => http.Response(
        jsonEncode(_answers(e, e == 'dasha' ? today() : '2027-01-24')), 200);
    await open(tester);
    override = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(
        endpoints().sublist(4), ['market-signal-weekly', 'mind-energy-monthly']);
    expect(find.text('Cautious'), findsOneWidget);
  });

  testWidgets('cached parts show while the server is busy', (tester) async {
    await open(tester);
    await tester.pumpWidget(const SizedBox());

    // As on another day of the same week and month: two parts are missing.
    final box = Hive.box<String>('cache');
    for (final key in box.keys.toList()) {
      if ('$key'.contains('dasha') || '$key'.contains('career')) {
        await tester.runAsync(() => box.delete(key));
      }
    }
    sent.clear();
    override = (_) async => http.Response('', 503);
    await open(tester);
    expect(endpoints(), ['dasha']);
    expect(find.text(ApiFailure.busy.message), findsNWidgets(2));
    expect(find.text('Cautious'), findsOneWidget);
    expect(find.text('61'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps what was there', (tester) async {
    await open(tester);
    override = (_) async => throw http.ClientException('raw text');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text(ApiFailure.noConnection.message), findsOneWidget);
    expect(find.text('Cautious'), findsOneWidget);
    expect(find.text('61'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a day the server has no scores for is not shown as zeros',
      (tester) async {
    override = (e) async => http.Response(
        jsonEncode(e == 'mind-energy-monthly'
            ? {
                'days': [
                  {'date': today(), 'overthinking': null, 'focus': null}
                ]
              }
            : _answers(e, today())),
        200);
    await open(tester);
    expect(find.text('No scores for today.'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('an open screen moves on at midnight', (tester) async {
    now = DateTime(2027, 1, 29, 23, 59); // a Friday
    await open(tester);
    now = DateTime(2027, 1, 30);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Saturday 30 January'), findsOneWidget);
    expect(find.text('Closed for the weekend.'), findsOneWidget);
  });

  testWidgets('an answer for yesterday arriving late is ignored',
      (tester) async {
    final late = Completer<http.Response>();
    override = (_) => late.future;
    await open(tester);
    override = null;
    now = DateTime(2027, 1, 26, 7);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(sent, hasLength(5));

    late.complete(http.Response('', 503));
    await tester.pumpAndSettle();
    expect(find.text(ApiFailure.busy.message), findsNothing);
    expect(sent, hasLength(5));
  });

  testWidgets('refresh is off while loading', (tester) async {
    final first = Completer<http.Response>();
    override = (_) => first.future;
    await open(tester);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    first.complete(http.Response('', 503));
  });

  testWidgets('refresh asks again for everything', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(sent, hasLength(8));
  });

  testWidgets('coming back on a later day loads that day', (tester) async {
    await open(tester);
    void resume() {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    resume();
    await tester.pumpAndSettle();
    expect(sent, hasLength(4));

    now = DateTime(2027, 1, 26, 7);
    resume();
    await tester.pumpAndSettle();
    expect(find.text('Tuesday 26 January'), findsOneWidget);
    expect(jsonDecode(sent[4].body)['transitDate'], '2027-01-26');
  });

  testWidgets('leaving stops the sending', (tester) async {
    final first = Completer<http.Response>();
    override = (_) => first.future;
    await open(tester);
    await tester.pumpWidget(const SizedBox());
    first.complete(http.Response('{}', 200));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await open(tester, size: const Size(320, 568), textScale: 2);
    await tester.scrollUntilVisible(
        find.text('Each score is from 0 to 100.'), 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens from the menu', (tester) async {
    override = (_) async => http.Response('', 503);
    // The test font is far wider than the real one.
    tester.platformDispatcher.textScaleFactorTestValue = 0.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const MaterialApp(home: PredictionsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily Brief'));
    await tester.pumpAndSettle();
    expect(find.byType(DailyBriefScreen), findsOneWidget);
  });
}
