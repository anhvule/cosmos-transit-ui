import 'package:cosmictransit/models/mind_energy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MindEnergyMonth.fromJson', () {
    test('parses scores, period and drivers', () {
      final month = MindEnergyMonth.fromJson({
        'month': '2026-11',
        'days': [
          {
            'date': '2026-11-01',
            'overthinking': 62,
            'vitality': 41,
            'focus': 55,
            'irritability': 48,
            'steadiness': 60,
            'period': {
              'mahadasha': 'Jupiter',
              'antardasha': 'Saturn',
              'pratyantardasha': 'Mercury',
              'pratyantardashaStart': '2026-10-20',
              'pratyantardashaEnd': '2026-12-02',
            },
            'drivers': [
              {'metric': 'vitality', 'label': 'Sun in the 8th', 'delta': -8},
            ],
          },
        ],
      });

      expect(month.month, '2026-11');
      final day = month.days.single;
      expect(day.dayOfMonth, 1);
      expect(day.valueOf(MindEnergyScore.overthinking), 62);
      expect(day.valueOf(MindEnergyScore.steadiness), 60);
      expect(day.period!.summary, 'Jupiter · Saturn · Mercury');
      expect(day.drivers.single.score, MindEnergyScore.vitality);
      expect(day.drivers.single.delta, -8);
    });

    test('a day without transit data has no scores, not zeros', () {
      final month = MindEnergyMonth.fromJson({
        'month': '2026-11',
        'days': [
          {
            'date': '2026-11-02',
            'overthinking': null,
            'vitality': null,
            'focus': null,
            'irritability': null,
            'steadiness': null,
            'period': null,
            'drivers': [],
          },
        ],
      });

      final day = month.days.single;
      for (final s in MindEnergyScore.values) {
        expect(day.valueOf(s), isNull);
      }
      expect(day.period, isNull);
      expect(day.drivers, isEmpty);
    });

    test('tolerates a missing days list and an unknown driver metric', () {
      expect(MindEnergyMonth.fromJson({'month': '2026-11'}).days, isEmpty);

      final driver = MindEnergyDriver.fromJson(
          {'metric': 'luck', 'label': 'New rule', 'delta': 3});
      expect(driver.score, isNull);
    });
  });

  group('MindEnergyScore.favourability', () {
    test('keeps the value where higher is better', () {
      expect(MindEnergyScore.vitality.favourability(80), 80);
      expect(MindEnergyScore.focus.favourability(20), 20);
    });

    test('inverts the value where higher is harder', () {
      expect(MindEnergyScore.overthinking.favourability(80), 20);
      expect(MindEnergyScore.irritability.favourability(10), 90);
    });
  });
}
