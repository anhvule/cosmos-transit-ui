import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/mind_energy.dart';
import '../../services/prediction_api_service.dart';
import '../../widgets/cosmic_loader.dart';

/// Monthly Mind & Energy scores — wraps /api/mind-energy-monthly.
///
/// Chips pick one of the five scores, the month shows as a calendar grid
/// coloured by how favourable each day is for that score, and tapping a day
/// lists all five scores plus the drivers behind them.
class MindEnergyScreen extends StatefulWidget {
  final PredictionRequest request;

  const MindEnergyScreen({super.key, required this.request});

  @override
  State<MindEnergyScreen> createState() => _MindEnergyScreenState();
}

class _MindEnergyScreenState extends State<MindEnergyScreen> {
  late DateTime _month; // first day of the shown month
  MindEnergyScore _score = MindEnergyScore.vitality;
  MindEnergyMonth? _data;
  String? _selectedDate; // YYYY-MM-DD
  String? _error;
  bool _loading = false;

  /// Bumped per fetch so a slow response for a month the user has already
  /// stepped away from is dropped.
  int _fetchToken = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
  }

  String get _monthKey => DateFormat('yyyy-MM').format(_month);

  Future<void> _fetch({bool forceRefresh = false}) async {
    final token = ++_fetchToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await PredictionApiService.fetchMindEnergyMonthly(
        name: widget.request.name,
        birthDate: widget.request.birthDate,
        birthTime: widget.request.birthTime,
        latitude: widget.request.latitude,
        longitude: widget.request.longitude,
        timezone: widget.request.timezone,
        month: _monthKey,
        forceRefresh: forceRefresh,
      );
      if (!mounted || token != _fetchToken) return;
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      setState(() {
        _data = result;
        _selectedDate = result.days.any((d) => d.date == today) ? today : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token != _fetchToken) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _stepMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _data = null;
      _selectedDate = null;
    });
    _fetch();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B2E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1745),
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Mind & Energy'),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            _MonthStepper(
              label: DateFormat('MMMM y').format(_month),
              onPrevious: () => _stepMonth(-1),
              onNext: () => _stepMonth(1),
            ),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
          child: CosmicLoader(message: 'Scoring your month…'));
    }
    if (_error != null) {
      return _ErrorRetry(
          message: _error!, onRetry: () => _fetch(forceRefresh: true));
    }
    final data = _data;
    if (data == null || data.days.isEmpty) {
      return const Center(
        child: Text('No data.', style: TextStyle(color: Colors.white70)),
      );
    }

    MindEnergyDay? selected;
    for (final d in data.days) {
      if (d.date == _selectedDate) selected = d;
    }

    final bottomInset = MediaQuery.of(context).padding.bottom;
    return RefreshIndicator(
      onRefresh: () => _fetch(forceRefresh: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + bottomInset),
        children: [
          _ScoreChips(
            selected: _score,
            onSelected: (s) => setState(() => _score = s),
          ),
          const SizedBox(height: 6),
          Text(
            _score.higherIsBetter
                ? 'Higher is better. Green marks the easier days.'
                : 'Lower is better. Green marks the easier days.',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 12),
          _MonthGrid(
            month: _month,
            days: data.days,
            score: _score,
            selectedDate: _selectedDate,
            onDayTap: (d) => setState(() => _selectedDate = d.date),
          ),
          const SizedBox(height: 16),
          if (selected == null)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text('Tap a day to see all five scores.',
                    style: TextStyle(color: Colors.white54)),
              ),
            )
          else
            _DayDetail(day: selected, highlighted: _score),
        ],
      ),
    );
  }
}

/// Red (0) through amber (50) to green (100).
Color _favourabilityColor(int favourability) {
  const bad = Color(0xFFE5484D);
  const mid = Color(0xFFE2A93B);
  const good = Color(0xFF3FB97A);
  final t = favourability.clamp(0, 100) / 100;
  return t < 0.5
      ? Color.lerp(bad, mid, t * 2)!
      : Color.lerp(mid, good, (t - 0.5) * 2)!;
}

// ─── Sub-widgets ──────────────────────────────────────────────────────────────

class _MonthStepper extends StatelessWidget {
  final String label;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _MonthStepper({
    required this.label,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: onPrevious,
            icon: const Icon(Icons.chevron_left, color: Colors.white70),
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _ScoreChips extends StatelessWidget {
  final MindEnergyScore selected;
  final ValueChanged<MindEnergyScore> onSelected;

  const _ScoreChips({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in MindEnergyScore.values)
          GestureDetector(
            onTap: () => onSelected(s),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: s == selected
                    ? const Color(0xFF7C4DFF)
                    : Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: Colors.white
                        .withValues(alpha: s == selected ? 0.0 : 0.14)),
              ),
              child: Text(
                s.label,
                style: TextStyle(
                  color: s == selected ? Colors.white : Colors.white70,
                  fontSize: 13,
                  fontWeight:
                      s == selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final List<MindEnergyDay> days;
  final MindEnergyScore score;
  final String? selectedDate;
  final ValueChanged<MindEnergyDay> onDayTap;

  const _MonthGrid({
    required this.month,
    required this.days,
    required this.score,
    required this.selectedDate,
    required this.onDayTap,
  });

  @override
  Widget build(BuildContext context) {
    // Monday-first: DateTime.weekday is 1 (Mon) to 7 (Sun).
    final leadingBlanks = DateTime(month.year, month.month, 1).weekday - 1;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

    return Column(
      children: [
        Row(
          children: [
            for (final w in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
              Expanded(
                child: Center(
                  child: Text(w,
                      style: const TextStyle(
                          color: Colors.white38, fontSize: 11)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 0.9,
          children: [
            for (var i = 0; i < leadingBlanks; i++) const SizedBox.shrink(),
            for (final d in days)
              _DayCell(
                day: d,
                value: d.valueOf(score),
                score: score,
                isSelected: d.date == selectedDate,
                isToday: d.date == today,
                onTap: () => onDayTap(d),
              ),
          ],
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  final MindEnergyDay day;
  final int? value;
  final MindEnergyScore score;
  final bool isSelected;
  final bool isToday;
  final VoidCallback onTap;

  const _DayCell({
    required this.day,
    required this.value,
    required this.score,
    required this.isSelected,
    required this.isToday,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final v = value;
    final fill = v == null
        ? Colors.white.withValues(alpha: 0.05)
        : _favourabilityColor(score.favourability(v)).withValues(alpha: 0.75);
    return Semantics(
      button: true,
      selected: isSelected,
      label: '${day.date}, ${score.label} ${v ?? 'not available'}',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? Colors.white
                  : isToday
                      ? Colors.white54
                      : Colors.transparent,
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${day.dayOfMonth ?? ''}',
                style: const TextStyle(color: Colors.white70, fontSize: 10),
              ),
              Text(
                v?.toString() ?? '–',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayDetail extends StatelessWidget {
  final MindEnergyDay day;
  final MindEnergyScore highlighted;

  const _DayDetail({required this.day, required this.highlighted});

  String get _title {
    final parsed = DateTime.tryParse(day.date);
    return parsed == null ? day.date : DateFormat('EEEE, d MMMM').format(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final period = day.period?.summary ?? '';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1745),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
          if (period.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text('Dasha: $period',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
          const SizedBox(height: 12),
          for (final s in MindEnergyScore.values)
            _ScoreRow(
                score: s, value: day.valueOf(s), highlighted: s == highlighted),
          if (day.drivers.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('What moved the scores',
                style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            for (final d in day.drivers) _DriverRow(driver: d),
          ],
        ],
      ),
    );
  }
}

class _ScoreRow extends StatelessWidget {
  final MindEnergyScore score;
  final int? value;
  final bool highlighted;

  const _ScoreRow({
    required this.score,
    required this.value,
    required this.highlighted,
  });

  @override
  Widget build(BuildContext context) {
    final v = value;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(
              score.label,
              style: TextStyle(
                color: highlighted ? Colors.white : Colors.white70,
                fontSize: 13,
                fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: v == null ? 0 : v.clamp(0, 100) / 100,
                minHeight: 8,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                valueColor: AlwaysStoppedAnimation(v == null
                    ? Colors.transparent
                    : _favourabilityColor(score.favourability(v))),
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: Text(
              v?.toString() ?? '–',
              textAlign: TextAlign.right,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _DriverRow extends StatelessWidget {
  final MindEnergyDriver driver;

  const _DriverRow({required this.driver});

  @override
  Widget build(BuildContext context) {
    final score = driver.score;
    // A rise helps only the scores where higher is better.
    final helps =
        score == null ? null : (driver.delta > 0) == score.higherIsBetter;
    final color = helps == null
        ? Colors.white70
        : helps
            ? const Color(0xFF3FB97A)
            : const Color(0xFFE5484D);
    final sign = driver.delta > 0 ? '+' : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(driver.label,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
          const SizedBox(width: 8),
          Text(
            '${score?.label ?? 'Score'} $sign${driver.delta}',
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorRetry({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('🌌', style: TextStyle(fontSize: 48)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF7C4DFF),
                foregroundColor: Colors.white,
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
