import 'dart:convert';

import 'package:hive/hive.dart';

import '../models/favourite.dart';

/// Favourites kept on this device, in their own Hive box.
///
/// They used to live on the server, scoped by the device key, where a
/// deploy could wipe them. [importFromServerOnce] copies any that are still
/// there onto the device the first time it succeeds.
class FavouritesStore {
  static const String boxName = 'favourites';
  static const String _cacheBox = 'cache';
  static const String _importedKey = 'favourites_imported_from_server';

  static Box<String> get _box => Hive.box<String>(boxName);

  static Future<int>? _importing;

  /// All favourites, newest transit date first.
  static List<Favourite> list() {
    final items = <Favourite>[];
    for (final key in _box.keys) {
      if (key is! int) continue;
      final item = _decode(key, _box.get(key));
      if (item != null) items.add(item);
    }
    items.sort((a, b) {
      final byDate = b.transitDate.compareTo(a.transitDate);
      return byDate != 0 ? byDate : b.id.compareTo(a.id);
    });
    return items;
  }

  static Future<Favourite> add({
    required String transitDate, // YYYY-MM-DD
    String? title,
    required String description,
    String? createdAt,
  }) async {
    final row = _row(
      transitDate: transitDate,
      title: title,
      description: description,
      createdAt: createdAt ?? _nowUtc(),
    );
    final id = await _box.add(jsonEncode(row));
    return Favourite.fromJson({...row, 'id': id});
  }

  static Map<String, dynamic> _row({
    required String transitDate,
    required String? title,
    required String description,
    required String createdAt,
  }) =>
      {
        'transitDate': transitDate,
        'title': (title == null || title.trim().isEmpty) ? null : title,
        'description': description,
        'createdAt': createdAt,
      };

  static Future<void> delete(int id) => _box.delete(id);

  /// Copy this install's server-side favourites onto the device, once.
  ///
  /// Returns how many were added. A failed fetch leaves the import pending
  /// for the next call; rows already on the device are skipped, so a retry
  /// adds no duplicates. Server rows are left alone.
  static Future<int> importFromServerOnce(
      Future<List<Favourite>> Function() fetch) {
    return _importing ??= _import(fetch).whenComplete(() => _importing = null);
  }

  static Future<int> _import(Future<List<Favourite>> Function() fetch) async {
    final flags = Hive.box<String>(_cacheBox);
    if (flags.get(_importedKey) != null) return 0;
    final List<Favourite> remote;
    try {
      remote = await fetch();
    } catch (_) {
      return 0;
    }
    final seen = list().map(_signature).toSet();
    final rows = [
      for (final f in remote)
        if (seen.add(_signature(f)))
          jsonEncode(_row(
            transitDate: f.transitDate,
            title: f.title,
            description: f.description,
            createdAt: f.createdAt,
          )),
    ];
    // One write, so closing the app midway can't leave half an import. The
    // flag comes last: if the write fails, the next call imports again.
    await _box.addAll(rows);
    await flags.put(_importedKey, '1');
    return rows.length;
  }

  static String _signature(Favourite f) =>
      jsonEncode([f.transitDate, f.title, f.description, f.createdAt]);

  static Favourite? _decode(int id, String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return Favourite.fromJson({...json, 'id': id});
    } catch (_) {
      return null; // one unreadable row must not hide the rest
    }
  }

  /// "YYYY-MM-DD HH:MM:SS" in UTC, the format the server rows carry.
  static String _nowUtc() =>
      DateTime.now().toUtc().toIso8601String().substring(0, 19).replaceFirst('T', ' ');
}
