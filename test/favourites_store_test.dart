import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:cosmictransit/models/favourite.dart';
import 'package:cosmictransit/services/favourites_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

Favourite _remote(String date, String description, {String? title}) =>
    Favourite.fromJson({
      'id': 99,
      'userKey': 'abc',
      'transitDate': date,
      'title': title,
      'description': description,
      'createdAt': '2026-05-01 08:00:00',
    });

/// Fails while the import is turning the rows into something to store.
class _FailsPartway extends ListBase<Favourite> {
  _FailsPartway(this._rows);
  final List<Favourite> _rows;
  @override
  int get length => _rows.length + 1;
  @override
  set length(int value) => throw UnsupportedError('fixed');
  @override
  Favourite operator [](int i) =>
      i < _rows.length ? _rows[i] : throw StateError('write failed');
  @override
  void operator []=(int i, Favourite value) => throw UnsupportedError('fixed');
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('favourites_store_test');
    Hive.init(dir.path);
    await Hive.openBox<String>('cache');
    await Hive.openBox<String>(FavouritesStore.boxName);
  });

  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('add then list returns the favourite, newest transit date first',
      () async {
    await FavouritesStore.add(transitDate: '2026-03-01', description: 'older');
    final newer = await FavouritesStore.add(
        transitDate: '2026-06-15', title: 'Trip', description: 'newer');

    final items = FavouritesStore.list();
    expect(items.map((f) => f.transitDate), ['2026-06-15', '2026-03-01']);
    expect(items.first.id, newer.id);
    expect(items.first.title, 'Trip');
    expect(items.first.createdAt, matches(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$'));
  });

  test('a blank title is stored as no title', () async {
    final f = await FavouritesStore.add(
        transitDate: '2026-03-01', title: '  ', description: 'x');
    expect(f.title, isNull);
    expect(FavouritesStore.list().single.title, isNull);
  });

  test('delete removes only that favourite', () async {
    final a = await FavouritesStore.add(transitDate: '2026-03-01', description: 'a');
    await FavouritesStore.add(transitDate: '2026-03-02', description: 'b');

    await FavouritesStore.delete(a.id);

    expect(FavouritesStore.list().single.description, 'b');
  });

  group('importFromServerOnce', () {
    test('copies server favourites and keeps their created time', () async {
      final added = await FavouritesStore.importFromServerOnce(
          () async => [_remote('2026-04-04', 'from server', title: 'Old')]);

      expect(added, 1);
      final f = FavouritesStore.list().single;
      expect(f.title, 'Old');
      expect(f.description, 'from server');
      expect(f.createdAt, '2026-05-01 08:00:00');
    });

    test('does not fetch again once it has succeeded', () async {
      await FavouritesStore.importFromServerOnce(
          () async => [_remote('2026-04-04', 'one')]);
      var calls = 0;
      final added = await FavouritesStore.importFromServerOnce(() async {
        calls++;
        return [_remote('2026-04-05', 'two')];
      });

      expect(added, 0);
      expect(calls, 0);
      expect(FavouritesStore.list(), hasLength(1));
    });

    test('a failed fetch adds nothing and is retried next time', () async {
      final failed = await FavouritesStore.importFromServerOnce(
          () async => throw Exception('offline'));
      expect(failed, 0);

      final added = await FavouritesStore.importFromServerOnce(
          () async => [_remote('2026-04-04', 'one')]);
      expect(added, 1);
    });

    test('skips rows already on the device', () async {
      await FavouritesStore.add(
          transitDate: '2026-04-04',
          description: 'one',
          createdAt: '2026-05-01 08:00:00');

      final added = await FavouritesStore.importFromServerOnce(() async =>
          [_remote('2026-04-04', 'one'), _remote('2026-04-05', 'two')]);

      expect(added, 1);
      expect(FavouritesStore.list(), hasLength(2));
    });

    test('two imports at once fetch once and add no duplicates', () async {
      var calls = 0;
      final answer = Completer<List<Favourite>>();
      Future<List<Favourite>> fetch() {
        calls++;
        return answer.future;
      }

      final both = Future.wait([
        FavouritesStore.importFromServerOnce(fetch),
        FavouritesStore.importFromServerOnce(fetch),
      ]);
      answer.complete(
          [_remote('2026-04-04', 'one'), _remote('2026-04-05', 'two')]);
      await both;

      expect(calls, 1);
      expect(FavouritesStore.list(), hasLength(2));
    });

    test('an import that fails partway is retried next time', () async {
      await expectLater(
        FavouritesStore.importFromServerOnce(() async => _FailsPartway(
            [_remote('2026-04-04', 'one')])),
        throwsStateError,
      );

      final added = await FavouritesStore.importFromServerOnce(
          () async => [_remote('2026-04-04', 'one')]);

      expect(added, 1);
      expect(FavouritesStore.list(), hasLength(1));
    });

    test('an unreadable server row does not block the others', () {
      final items = Favourite.listFromJson([
        {'id': 1, 'transitDate': null, 'description': 'bad'},
        'not a row',
        {'id': 2, 'transitDate': '2026-04-04', 'description': 'good'},
      ]);
      expect(items.single.description, 'good');
    });

    test('an empty server list still marks the import done', () async {
      await FavouritesStore.importFromServerOnce(() async => []);
      var calls = 0;
      await FavouritesStore.importFromServerOnce(() async {
        calls++;
        return [];
      });
      expect(calls, 0);
    });
  });
}
