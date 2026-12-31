/// Models for POST /api/mind-energy-monthly: five daily Mind & Energy scores
/// (0-100) for one month, with the rules ("drivers") that moved them.

/// The five Mind & Energy scores. [apiKey] is the JSON field name.
enum MindEnergyScore {
  overthinking('overthinking', 'Overthinking', higherIsBetter: false),
  vitality('vitality', 'Vitality', higherIsBetter: true),
  focus('focus', 'Focus', higherIsBetter: true),
  irritability('irritability', 'Irritability', higherIsBetter: false),
  steadiness('steadiness', 'Steadiness', higherIsBetter: true);

  final String apiKey;
  final String label;

  /// False for the scores where a high number is a harder day.
  final bool higherIsBetter;

  const MindEnergyScore(this.apiKey, this.label, {required this.higherIsBetter});

  static MindEnergyScore? fromApiKey(String? key) {
    for (final s in values) {
      if (s.apiKey == key) return s;
    }
    return null;
  }

  /// How good [value] is for the native, 0 (worst) to 100 (best), whatever
  /// the score's direction. Used for colouring only; the raw value is shown.
  int favourability(int value) =>
      (higherIsBetter ? value : 100 - value).clamp(0, 100).toInt();
}

/// One rule that moved one score on one day.
class MindEnergyDriver {
  /// Null when the backend names a score this app version does not know.
  final MindEnergyScore? score;
  final String label;
  final int delta;

  const MindEnergyDriver({
    required this.score,
    required this.label,
    required this.delta,
  });

  factory MindEnergyDriver.fromJson(Map<String, dynamic> json) =>
      MindEnergyDriver(
        score: MindEnergyScore.fromApiKey(json['metric'] as String?),
        label: (json['label'] ?? '').toString(),
        delta: (json['delta'] as num?)?.round() ?? 0,
      );
}

/// The dasha lords running on a day.
class MindEnergyPeriod {
  final String? mahadasha;
  final String? antardasha;
  final String? pratyantardasha;

  const MindEnergyPeriod({
    this.mahadasha,
    this.antardasha,
    this.pratyantardasha,
  });

  factory MindEnergyPeriod.fromJson(Map<String, dynamic> json) =>
      MindEnergyPeriod(
        mahadasha: json['mahadasha'] as String?,
        antardasha: json['antardasha'] as String?,
        pratyantardasha: json['pratyantardasha'] as String?,
      );

  /// e.g. "Jupiter · Saturn · Mercury"; empty when nothing is known.
  String get summary => [mahadasha, antardasha, pratyantardasha]
      .whereType<String>()
      .where((s) => s.isNotEmpty)
      .join(' · ');
}

class MindEnergyDay {
  final String date; // YYYY-MM-DD

  /// A score is absent when the backend had no transit data for the day.
  final Map<MindEnergyScore, int> scores;
  final MindEnergyPeriod? period;
  final List<MindEnergyDriver> drivers;

  const MindEnergyDay({
    required this.date,
    required this.scores,
    required this.period,
    required this.drivers,
  });

  /// Null when the day has no value for [score].
  int? valueOf(MindEnergyScore score) => scores[score];

  /// Day of month, or null if [date] is malformed.
  int? get dayOfMonth =>
      date.length >= 10 ? int.tryParse(date.substring(8, 10)) : null;

  factory MindEnergyDay.fromJson(Map<String, dynamic> json) {
    final scores = <MindEnergyScore, int>{};
    for (final s in MindEnergyScore.values) {
      final v = json[s.apiKey];
      if (v is num) scores[s] = v.round();
    }
    final period = json['period'];
    final drivers = json['drivers'];
    return MindEnergyDay(
      date: (json['date'] ?? '').toString(),
      scores: scores,
      period: period is Map
          ? MindEnergyPeriod.fromJson(Map<String, dynamic>.from(period))
          : null,
      drivers: drivers is List
          ? drivers
              .whereType<Map>()
              .map((d) =>
                  MindEnergyDriver.fromJson(Map<String, dynamic>.from(d)))
              .toList()
          : const [],
    );
  }
}

class MindEnergyMonth {
  final String month; // YYYY-MM
  final List<MindEnergyDay> days;

  const MindEnergyMonth({required this.month, required this.days});

  factory MindEnergyMonth.fromJson(Map<String, dynamic> json) {
    final days = json['days'];
    return MindEnergyMonth(
      month: (json['month'] ?? '').toString(),
      days: days is List
          ? days
              .whereType<Map>()
              .map((d) => MindEnergyDay.fromJson(Map<String, dynamic>.from(d)))
              .toList()
          : const [],
    );
  }
}
