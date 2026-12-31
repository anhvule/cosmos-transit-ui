import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cosmictransit/models/user_profile.dart';
import 'package:cosmictransit/screens/predictions/predictions_screen.dart';
import 'package:cosmictransit/services/api_exception.dart';
import 'package:cosmictransit/services/prediction_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One request the screen sent, answered by the test when it wants to.
class _Sent {
  final String endpoint;
  final String name;
  final _answer = Completer<http.Response>();

  _Sent(http.Request r)
      : endpoint = r.url.pathSegments.last,
        name = (jsonDecode(r.body) as Map)['name'] as String;

  void ok(String text) => _answer.complete(http.Response(
      jsonEncode({
        'date': '2026-01-01',
        'rulers': [
          {'description': text, 'interpretation': ''}
        ],
      }),
      200));

  void fail() => _answer.completeError(http.ClientException('raw text'));

  void status(int code) =>
      _answer.complete(http.Response('{"error":"raw body"}', code));
}

void main() {
  late List<_Sent> sent;
  List<String> endpoints() => [for (final s in sent) s.endpoint];

  setUp(() async {
    await Hive.openBox<String>('cache', bytes: Uint8List(0));
    await Hive.openBox<UserProfile>('profile', bytes: Uint8List(0));
    sent = [];
    PredictionApiService.clientFactory = () => MockClient((r) {
          final s = _Sent(r);
          sent.add(s);
          return s._answer.future;
        });
  });

  tearDown(() async {
    PredictionApiService.clientFactory = http.Client.new;
    await Hive.close();
  });

  // The loader animates forever, so pumpAndSettle would never return.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PredictionsScreen()));
    await settle(tester);
  }

  Future<void> tapTab(WidgetTester tester, String label) async {
    final tab = find.widgetWithText(Tab, label);
    await tester.ensureVisible(tab); // the tab bar scrolls
    await settle(tester);
    await tester.tap(tab);
    await settle(tester);
  }

  Future<void> refresh(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
  }

  /// Starts a new fetch under another name while one may be running.
  Future<void> fetchAs(WidgetTester tester, String name) async {
    await tester.tap(find.byIcon(Icons.tune));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
    await tester.tap(find.text('Get Predictions'));
    await settle(tester);
  }

  /// Leaves the screen at the end and lets unanswered requests time out, so
  /// no timer outlives the test.
  void screenTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  screenTest('sends one reading at a time, areas then dasha', (tester) async {
    await open(tester);
    const order = ['career', 'relationship', 'advice', 'food', 'dasha'];
    for (var i = 0; i < order.length; i++) {
      expect(endpoints(), order.sublist(0, i + 1));
      i < 4 ? sent[i].ok('text $i') : sent[i].status(500);
      await settle(tester);
    }
    expect(sent, hasLength(5));
    expect(find.text('text 0'), findsOneWidget);
    await tapTab(tester, 'Current Dasha');
    expect(find.text(ApiFailure.server.message), findsOneWidget);
  });

  screenTest('stops after a busy answer and says so on every tab',
      (tester) async {
    await open(tester);
    sent[0].ok('career text');
    await settle(tester);
    sent[1].status(503);
    await settle(tester);

    expect(endpoints(), ['career', 'relationship']);
    expect(find.text('career text'), findsOneWidget);
    for (final tab in ['Relationship', 'Advice', 'Food', 'Current Dasha']) {
      await tapTab(tester, tab);
      expect(find.text(ApiFailure.busy.message), findsOneWidget, reason: tab);
      expect(find.text('Retry'), findsOneWidget, reason: tab);
    }
    expect(sent, hasLength(2));

    // Retry fetches that tab only.
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(endpoints(), ['career', 'relationship', 'dasha']);
  });

  screenTest('stops after the daily limit', (tester) async {
    await open(tester);
    sent[0].status(429);
    await settle(tester);
    expect(endpoints(), ['career']);
    await tapTab(tester, 'Food');
    expect(find.text(ApiFailure.dailyLimit.message), findsOneWidget);
  });

  screenTest('stops when the server never answers', (tester) async {
    await open(tester);
    await tester.pump(const Duration(minutes: 2));
    await settle(tester);
    expect(endpoints(), ['career']);
    await tapTab(tester, 'Current Dasha');
    expect(find.text(ApiFailure.timeout.message), findsOneWidget);
  });

  screenTest('stops when there is no connection', (tester) async {
    await open(tester);
    sent[0].fail();
    await settle(tester);
    sent[1].fail(); // the one automatic second try
    await settle(tester);
    expect(endpoints(), ['career', 'career']);
    await tapTab(tester, 'Food');
    expect(find.text(ApiFailure.noConnection.message), findsOneWidget);
  });

  screenTest('another failure does not stop the rest', (tester) async {
    await open(tester);
    sent[0].status(500);
    await settle(tester);
    expect(endpoints(), ['career', 'relationship']);
    expect(find.text(ApiFailure.server.message), findsOneWidget);
  });

  screenTest('sends the visible tab first', (tester) async {
    await open(tester);
    sent[0].status(503);
    await settle(tester);

    await tapTab(tester, 'Advice');
    await refresh(tester);
    expect(endpoints().last, 'advice');
    sent.last.ok('advice text');
    await settle(tester);
    expect(find.text('advice text'), findsOneWidget);
    expect(endpoints().last, 'career');
    sent.last.status(503);
    await settle(tester);

    await tapTab(tester, 'Current Dasha');
    await refresh(tester);
    expect(endpoints().last, 'dasha');
  });

  screenTest('cached readings show without waiting for the network',
      (tester) async {
    await open(tester);
    sent[0].ok('career text');
    await settle(tester);
    sent[1].ok('relationship text');
    await settle(tester);
    sent[2].status(503);
    await settle(tester);

    // Advice is first in line and unanswered; the cached tabs show anyway.
    await tapTab(tester, 'Advice');
    await refresh(tester);
    expect(endpoints().sublist(3), ['advice']);
    await tapTab(tester, 'Career');
    expect(find.text('career text'), findsOneWidget);
    await tapTab(tester, 'Relationship');
    expect(find.text('relationship text'), findsOneWidget);
    expect(sent, hasLength(4));
  });

  screenTest('a stale answer arriving last does not replace the new one',
      (tester) async {
    await open(tester);
    await fetchAs(tester, 'Second');
    expect([for (final s in sent) s.name], ['Astrologer', 'Second']);

    sent[1].ok('new text');
    await settle(tester);
    sent[0].ok('old text');
    await settle(tester);

    expect(find.text('new text'), findsOneWidget);
    expect(find.text('old text'), findsNothing);
    // Only the new fetch went on sending.
    expect([for (final s in sent) s.name], ['Astrologer', 'Second', 'Second']);
  });

  screenTest('a stale answer arriving first is ignored', (tester) async {
    await open(tester);
    await fetchAs(tester, 'Second');

    sent[0].status(503);
    await settle(tester);
    expect(find.text(ApiFailure.busy.message), findsNothing);
    expect(sent, hasLength(2));

    sent[1].ok('new text');
    await settle(tester);
    expect(find.text('new text'), findsOneWidget);
  });

  screenTest('a new fetch that cannot start leaves no tab loading',
      (tester) async {
    await open(tester);
    await fetchAs(tester, '');
    expect(find.text('Please fill all fields correctly.'), findsOneWidget);
    expect(find.text('Reading the cosmos...'), findsNothing);

    sent[0].ok('old text');
    await settle(tester);
    expect(sent, hasLength(1));
  });

  screenTest('leaving the screen stops the sending', (tester) async {
    await open(tester);
    await tester.pumpWidget(const SizedBox());
    sent[0].ok('text');
    await settle(tester);
    expect(sent, hasLength(1));
  });
}
