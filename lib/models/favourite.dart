// One bookmarked transit date with a user-written memory note.
//
// Stored on the device by FavouritesStore; the same shape parses the rows the
// old /api/favourites endpoint returns, for the one-time import. transitDate
// is "YYYY-MM-DD"; createdAt is "YYYY-MM-DD HH:MM:SS" UTC, kept as a plain
// string so we don't have to fight timezone parsing.
class Favourite {
  final int id;
  final String transitDate;
  final String? title;
  final String description;
  final String createdAt;

  Favourite({
    required this.id,
    required this.transitDate,
    required this.title,
    required this.description,
    required this.createdAt,
  });

  factory Favourite.fromJson(Map<String, dynamic> json) => Favourite(
        id: json['id'] as int,
        transitDate: json['transitDate'] as String,
        title: json['title'] as String?,
        description: (json['description'] as String?) ?? '',
        createdAt: (json['createdAt'] as String?) ?? '',
      );

  /// Parses rows from the server, leaving out any that can't be read so one
  /// bad row doesn't keep the others from being imported.
  static List<Favourite> listFromJson(List<dynamic> rows) {
    final items = <Favourite>[];
    for (final row in rows) {
      try {
        items.add(Favourite.fromJson(row as Map<String, dynamic>));
      } catch (_) {
        continue;
      }
    }
    return items;
  }
}
