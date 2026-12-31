import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/dasha_reading.dart';
import '../../models/market_signal.dart';
import '../../models/mind_energy.dart';
import '../../models/prediction_reading.dart';
import '../../services/api_exception.dart';
import '../../services/prediction_api_service.dart';
import '../mind_energy/mind_energy_metrics.dart';

enum _Part { dasha, events, market, scores }

/// Today on one page: active dasha, transits, market signal and Mind & Energy
/// scores. Built from calls other screens already make, so what those have
/// cached is reused. Always about today, whatever transit date the
/// predictions screen is on.
class DailyBriefScreen extends StatefulWidget {
  final PredictionRequest request;

  /// The clock. Tests set it.
  final DateTime Function() now;

  const DailyBriefScreen({
    super.key,
    required this.request,
    this.now = DateTime.now,
  });

  @override
  State<DailyBriefScreen> createState() => _DailyBriefScreenState();
}

class _DailyBriefScreenState extends State<DailyBriefScreen>
    with WidgetsBindingObserver {
  late DateTime _today;
  DashaReading? _dasha;
  PredictionReading? _events;
  MarketSignalDay? _market;
  MindEnergyDay? _scores;
  final Map<_Part, String> _errors = {};
  final Set<_Part> _loading = {};

  // Goes up with every _fetch; an older one stops sending and shows nothing.
  int _run = 0;

  // Moves an open screen on to the next day.
  Timer? _midnight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnight?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app may come back on a later day than the one on screen.
    if (state == AppLifecycleState.resumed &&
        !DateUtils.isSameDay(_today, widget.now())) {
      _fetch();
    }
  }

  bool get _marketClosed => _today.weekday >= DateTime.saturday;

  String get _todayKey => DateFormat('yyyy-MM-dd').format(_today);

  String get _monthKey => _todayKey.substring(0, 7);

  String get _mondayKey => DateFormat('yyyy-MM-dd').format(
      DateTime(_today.year, _today.month, _today.day - _today.weekday + 1));

  PredictionRequest get _request {
    final r = widget.request;
    return PredictionRequest(
      name: r.name,
      birthDate: r.birthDate,
      birthTime: r.birthTime,
      latitude: r.latitude,
      longitude: r.longitude,
      timezone: r.timezone,
      transitDate: _todayKey,
    );
  }

  /// Shows what is cached at once, then asks for the rest one at a time,
  /// because the server computes one reading at a time. With [refresh], asks
  /// for everything, and what was cached stays if the new answer fails.
  Future<void> _fetch({bool refresh = false}) async {
    final run = ++_run;
    _today = widget.now();
    _midnight?.cancel();
    _midnight = Timer(
        DateTime(_today.year, _today.month, _today.day + 1).difference(_today),
        _fetch);

    final pending = <_Part>[];
    setState(() {
      _dasha = null;
      _events = null;
      _market = null;
      _scores = null;
      _errors.clear();
      for (final part in _Part.values) {
        if (part == _Part.market && _marketClosed) continue;
        if (refresh || !_showCached(part)) pending.add(part);
      }
      _loading
        ..clear()
        ..addAll(pending);
    });

    ApiFailure? stoppedBy;
    String? refreshError;
    for (final part in pending) {
      VoidCallback? show;
      var message = stoppedBy?.message;
      if (message == null) {
        try {
          show = await _load(part);
        } catch (e) {
          if (e is ApiException && e.failure.stopsTheRest) {
            stoppedBy = e.failure;
          }
          message = plainErrorMessage(e);
        }
      }
      if (!mounted || run != _run) return;
      setState(() {
        _loading.remove(part);
        if (show != null) {
          show();
        } else if (refresh && _showCached(part)) {
          refreshError ??= message;
        } else {
          _errors[part] = message!;
        }
      });
    }
    if (refreshError != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(refreshError!)));
    }
  }

  /// Fills [part] from the cache. Returns false when it has to be fetched,
  /// also when what is cached can't be read or lacks today.
  bool _showCached(_Part part) {
    try {
      switch (part) {
        case _Part.dasha:
          _dasha = PredictionApiService.cachedDasha(_request);
          return _dasha != null;
        case _Part.events:
          _events =
              PredictionApiService.cached(PredictionArea.career, _request);
          return _events != null;
        case _Part.market:
          final week =
              PredictionApiService.cachedMarketSignalWeekly(_mondayKey);
          if (week == null) return false;
          _market = _dayOf<MarketSignalDay>(week.days, (d) => d.date, _todayKey);
          return true;
        case _Part.scores:
          final month =
              PredictionApiService.cachedMindEnergyMonthly(_request, _monthKey);
          if (month == null) return false;
          _scores = _dayOf<MindEnergyDay>(month.days, (d) => d.date, _todayKey);
          return true;
      }
    } on ApiException {
      return false;
    }
  }

  /// Fetches [part] from the server and returns what puts it on screen.
  Future<VoidCallback> _load(_Part part) async {
    final r = _request;
    final today = _todayKey;
    switch (part) {
      case _Part.dasha:
        final reading =
            await PredictionApiService.fetchDasha(r, forceRefresh: true);
        return () => _dasha = reading;
      case _Part.events:
        final reading = await PredictionApiService.fetch(
            PredictionArea.career, r,
            forceRefresh: true);
        return () => _events = reading;
      case _Part.market:
        final week = await PredictionApiService.fetchMarketSignalWeekly(
            weekStart: _mondayKey, forceRefresh: true);
        final day = _dayOf(week.days, (d) => d.date, today);
        return () => _market = day;
      case _Part.scores:
        final month = await PredictionApiService.fetchMindEnergyMonthly(
            name: r.name,
            birthDate: r.birthDate,
            birthTime: r.birthTime,
            latitude: r.latitude,
            longitude: r.longitude,
            timezone: r.timezone,
            month: _monthKey,
            forceRefresh: true);
        final day = _dayOf(month.days, (d) => d.date, today);
        return () => _scores = day;
    }
  }

  /// Today's row, or an unreadable-answer failure when it is missing.
  static T _dayOf<T>(List<T> days, String Function(T) dateOf, String date) =>
      days.firstWhere((d) => dateOf(d) == date,
          orElse: () => throw const ApiException(ApiFailure.unreadable));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B2E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1745),
        foregroundColor: Colors.white,
        title: const Text('Daily Brief'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed:
                _loading.isEmpty ? () => _fetch(refresh: true) : null,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              DateFormat('EEEE d MMMM').format(_today),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text('For ${widget.request.name}', style: _muted),
            const SizedBox(height: 16),
            _card(_Part.dasha, 'Dasha', _dashaBody),
            _card(_Part.events, "Today's transits", _eventsBody),
            _card(_Part.market, 'Market signal', _marketBody),
            _card(_Part.scores, 'Mind & Energy', _scoresBody),
            if (_loading.isEmpty && _errors.isNotEmpty)
              ElevatedButton(
                onPressed: _fetch,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7C4DFF),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Retry'),
              ),
          ],
        ),
      ),
    );
  }

  static const _muted = TextStyle(color: Colors.white70, fontSize: 13);
  static const _text = TextStyle(color: Colors.white, fontSize: 15);

  Widget _card(_Part part, String title, List<Widget> Function() body) {
    final error = _errors[part];
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1745),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 8),
          if (_loading.contains(part))
            const Text('Loading…', style: _muted)
          else if (error != null)
            Text(error, style: _muted)
          else
            ...body(),
        ],
      ),
    );
  }

  List<Widget> _dashaBody() {
    final d = _dasha!;
    Widget row(String label, DashaPeriod p) => _row(label,
        '${p.planet}, until ${DateFormat('d MMM yyyy').format(p.endDate.toLocal())}');
    return [
      row('Mahadasha', d.mahadasha),
      row('Antardasha', d.antardasha),
      row('Pratyantardasha', d.pratyantardasha),
    ];
  }

  List<Widget> _eventsBody() {
    final events = _events!.aspects;
    if (events.isEmpty) {
      return const [Text('No career transits today.', style: _text)];
    }
    return [
      for (final e in events)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(e.description, style: _text),
        ),
      const Text('From your career reading, where each one is explained.',
          style: _muted),
    ];
  }

  List<Widget> _marketBody() {
    if (_marketClosed) {
      return const [Text('Closed for the weekend.', style: _text)];
    }
    final m = _market!;
    final verdict = switch (m.verdict) {
      MarketVerdict.favourable => 'Favourable',
      MarketVerdict.cautious => 'Cautious',
      MarketVerdict.normal => 'Normal',
    };
    return [
      Text(verdict, style: _text.copyWith(fontWeight: FontWeight.w700)),
      if (m.summary.isNotEmpty) Text(m.summary, style: _muted),
      const SizedBox(height: 6),
      const Text("From three investors' birth charts. Not investment advice.",
          style: _muted),
    ];
  }

  List<Widget> _scoresBody() {
    final day = _scores!;
    if (!day.hasScores) {
      return const [Text('No scores for today.', style: _text)];
    }
    return [
      for (final m in mindEnergyMetrics) ...[
        _row(m.label, '${m.pick(day).round()}'),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: (m.pick(day) / 100).clamp(0.0, 1.0),
            minHeight: 6,
            color: m.color,
            backgroundColor: Colors.white12,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(height: 10),
      ],
      const Text('Each score is from 0 to 100.', style: _muted),
    ];
  }

  /// A label with its value beside it, or below when they don't fit.
  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            children: [
              Text(label, style: _text.copyWith(color: Colors.white70)),
              Text(value, style: _text),
            ],
          ),
        ),
      );
}
