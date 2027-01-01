import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../data/tour_store.dart';
import '../language.dart';
import '../logic/chart_data.dart';
import '../logic/geo.dart';
import '../logic/stats.dart';
import '../logic/tour_view.dart';
import '../models.dart';
import '../services/heart_rate_sensor.dart';
import '../services/location_source.dart';
import '../services/step_source.dart';
import 'tour_library.dart';

/// Records a tour between start and stop: GPS track and live heart rate. Can
/// be paused. Everything is saved every few seconds, so a crash costs very little.
class Recorder extends ChangeNotifier {
  Recorder(
    this._store,
    this._library,
    this._location,
    this._sensor, [
    this._stepSource = const NoSteps(),
  ]);

  final TourStore _store;
  final TourLibrary _library;
  final LocationSource _location;
  final HeartRateSensor _sensor;
  final StepSource _stepSource;

  static const _saveEvery = Duration(seconds: 5);

  Tour? _tour;

  /// Whether [_tour] has changed since it was saved.
  bool _tourChanged = false;
  bool _busy = false;
  TrackStats stats = TrackStats();

  /// The points since the start or the last pause.
  final track = <TrackPoint>[];

  /// The newest position, also during a pause.
  TrackPoint? lastPoint;

  /// Height over the way so far, in metres.
  List<ChartPoint> profile = const [];

  /// The way so far for the map: the simplified older part, which rarely
  /// changes, and the newest part. So hours of riding do not slow the map
  /// down.
  List<LatLng> line = const [];
  List<LatLng> lineEnd = const [];

  /// Points of [line] after which there was a pause.
  Set<int> breaks = const {};

  /// Milliseconds at each heart rate, for the calories during the tour.
  final _heartMillis = <int, int>{};
  HealthSample? _lastHeart;
  StreamSubscription<TrackPoint>? _positions;
  StreamSubscription<HealthSample>? _heartRate;
  Timer? _saveTimer;
  StreamSubscription<int>? _stepListener;

  /// Steps of the running hike, null when they cannot be counted.
  int? steps;
  int? _lastCount;
  final _stepTimes = <(DateTime, int)>[];

  /// Steps that are not saved yet, and since when.
  int _unsavedSteps = 0;
  DateTime? _unsavedSince;
  var _unsavedTrack = <TrackPoint>[];
  var _unsavedHealth = <HealthSample>[];
  Future<void> _saving = Future.value();

  /// Where the positions come from: GPS, or the virtual way of an indoor ride.
  late Stream<TrackPoint> _source = _location.positions;

  /// False for a ride that only tries out how it is. Nothing of it is saved.
  bool _isKept = true;

  Tour? get tour => _tour;
  bool get indoor => _tour?.indoor ?? false;
  bool get active => _tour != null;
  bool get busy => _busy;

  Pause? get _pause => switch (_tour?.pauses.lastOrNull) {
    final pause? when pause.to == null => pause,
    _ => null,
  };
  bool get paused => _pause != null;

  /// How long the running pause has lasted.
  Duration get resting =>
      DateTime.now().difference(_pause?.from ?? DateTime.now());

  /// Time since the start without the pauses.
  Duration get elapsed =>
      _tour?.copyWith(end: DateTime.now()).duration ?? Duration.zero;

  /// Where the running pause began.
  LatLng? _restingAt;
  static const _wayOff = 100.0;

  /// Whether the user moves on, but has forgotten the pause.
  bool get forgotPause {
    final (from, now) = (_restingAt, lastPoint);
    return paused &&
        from != null &&
        now != null &&
        (now.accuracy ?? 0) <= TrackStats.maxAccuracy &&
        distanceBetween(from, now.position) > _wayOff;
  }

  /// Starts a tour. Returns null when it runs, otherwise what is wrong.
  Future<String?> start({
    Sport sport = Sport.cycling,
    BikeKind? bike,
    String? name,
  }) async {
    if (active || _busy) return null;
    _busy = true;
    notifyListeners();
    try {
      final problem = await _location.prepare();
      if (problem != null) return problem;
      await _location.requestNotifications();
      _source = _location.positions;
      _isKept = true;
      await _begin(
        Tour(
          id: newId(),
          name: name ?? sport.tourLabel,
          sport: sport,
          start: DateTime.now(),
          bike: sport == Sport.cycling ? bike : null,
        ),
      );
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Starts a ride on the smart trainer, which needs no GPS. Its [positions]
  /// are virtual. Unless it [isKept], it can only be discarded.
  Future<String?> startIndoor(
    String name,
    Stream<TrackPoint> positions, {
    bool isKept = true,
  }) async {
    if (active || _busy) {
      return tr('Es läuft schon eine Tour.', 'A tour is already running.');
    }
    _busy = true;
    try {
      _source = positions;
      _isKept = isKept;
      await _begin(
        Tour(
          id: newId(),
          name: name,
          sport: Sport.cycling,
          start: DateTime.now(),
          indoor: true,
        ),
      );
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _begin(Tour tour) async {
    final sport = tour.sport;
    if (_isKept) await _store.saveTour(tour);
    stats = TrackStats(sport);
    track.clear();
    line = const [];
    lineEnd = const [];
    breaks = const {};
    profile = const [];
    _tourChanged = false;
    _heartMillis.clear();
    _lastHeart = null;
    lastPoint = null;
    _tour = tour;
    steps = null;
    _lastCount = null;
    _stepTimes.clear();
    _unsavedSteps = 0;
    _unsavedSince = tour.start;
    if (sport == Sport.hiking && await _stepSource.prepare()) {
      steps = 0;
    }
    _listen();
  }

  /// Nothing counts until [resume].
  Future<void> pause() async {
    final tour = _tour;
    if (tour == null || paused || _busy) return;
    final now = DateTime.now();
    _closeSteps(now);
    _stepTimes.clear();
    _lastHeart = null;
    _restingAt = lastPoint?.position;
    await _change(tour.copyWith(pauses: [...tour.pauses, Pause(now)]));
  }

  Future<void> resume() async {
    final tour = _tour;
    final pause = _pause;
    if (tour == null || pause == null || _busy) return;
    final now = DateTime.now();
    _unsavedSince = now;
    stats.newStretch();
    track.clear();
    if (lineEnd.isNotEmpty) {
      line = [...line, ...simplify(lineEnd, 2)];
      lineEnd = const [];
      breaks = {...breaks, line.length - 1};
    }
    await _change(
      tour.copyWith(
        pauses: [
          ...tour.pauses.take(tour.pauses.length - 1),
          Pause(pause.from, now),
        ],
      ),
    );
  }

  /// Saved at once: after a crash the pause must not count as riding.
  Future<void> _change(Tour tour) {
    _tour = tour;
    _tourChanged = true;
    notifyListeners();
    return _save();
  }

  /// The phone counts since its last start, so only the growth matters.
  void _onSteps(int count) {
    final last = _lastCount;
    _lastCount = count;
    if (paused || last == null || count <= last) return;
    steps = (steps ?? 0) + count - last;
    _unsavedSteps += count - last;
    _stepTimes.add((DateTime.now(), steps!));
  }

  /// Steps per minute over the last half minute.
  int? get cadence {
    final now = DateTime.now();
    _stepTimes.removeWhere((s) => now.difference(s.$1).inSeconds > 30);
    if (steps == null) return null;
    if (_stepTimes.length < 2) return 0;
    final (from, before) = _stepTimes.first;
    final (to, after) = _stepTimes.last;
    final seconds = to.difference(from).inMilliseconds / 1000;
    return seconds < 5 ? null : ((after - before) * 60 / seconds).round();
  }

  void _onHeartRate(HealthSample s) {
    if (paused) return;
    _unsavedHealth.add(s);
    final last = _lastHeart;
    _lastHeart = s;
    if (last == null) return;
    final millis = s.time.difference(last.time).inMilliseconds;
    // Longer without a value: the sensor was away.
    if (millis <= 0 || millis > 60000) return;
    _heartMillis.update(
      s.value.round(),
      (sum) => sum + millis,
      ifAbsent: () => millis,
    );
  }

  /// The running tour as if it ended now.
  Tour? get snapshot {
    final tour = _tour;
    if (tour == null) return null;
    return Tour(
      id: tour.id,
      name: tour.name,
      sport: tour.sport,
      start: tour.start,
      end: DateTime.now(),
      distance: stats.distance,
      moving: stats.moving,
      ascent: stats.ascent,
      maxSpeed: stats.maxSpeed,
      bike: tour.bike,
      pauses: tour.pauses,
      indoor: tour.indoor,
      power: stats.power,
      heartSeconds: {
        for (final e in _heartMillis.entries) e.key: (e.value / 1000).round(),
      },
    );
  }

  void _onPosition(TrackPoint p) {
    final tour = _tour;
    // The first fix can be an old one from before the start.
    if (tour == null || p.time.isBefore(tour.start)) return;
    lastPoint = p;
    if (!paused && !tour.pauses.cover(p.time)) {
      track.add(p);
      _unsavedTrack.add(p);
      stats.add(p);
      if ((p.accuracy ?? 0) <= TrackStats.maxAccuracy) _addToLine(p.position);
      _addToProfile();
    }
    notifyListeners();
  }

  void _addToProfile() {
    final height = stats.elevation;
    if (height == null) return;
    final last = profile.lastOrNull;
    if (last != null && stats.distance - last.x < 10) return;
    profile = thinOut([
      ...profile,
      ChartPoint(stats.distance, height),
    ], limit: 600);
  }

  void _addToLine(LatLng position) {
    final last = lineEnd.lastOrNull;
    if (last != null && distanceBetween(last, position) < 3) return;
    lineEnd = [...lineEnd, position];
    if (lineEnd.length <= 200) return;
    // Both parts share a point, so that there is no gap between them.
    line = [...line, ...simplify(lineEnd, 2)];
    lineEnd = [position];
  }

  /// Makes a sample of the steps since the last one.
  void _closeSteps(DateTime now) {
    if (_unsavedSteps == 0) return;
    _unsavedHealth.add(
      HealthSample(
        kind: HealthKind.steps,
        time: _unsavedSince!,
        end: now,
        value: _unsavedSteps.toDouble(),
        source: phoneSource,
      ),
    );
    _unsavedSteps = 0;
    _unsavedSince = now;
  }

  Future<void> _save() => _saving = _saving.then((_) async {
    final tour = _tour;
    if (tour == null) return;
    if (!_isKept) {
      _unsavedTrack.clear();
      _unsavedHealth.clear();
      return;
    }
    if (_tourChanged) {
      _tourChanged = false;
      try {
        await _store.saveTour(tour);
      } catch (_) {
        _tourChanged = true;
      }
    }
    final id = tour.id;
    _closeSteps(DateTime.now());
    if (_unsavedTrack.isEmpty && _unsavedHealth.isEmpty) return;
    final points = _unsavedTrack;
    final samples = _unsavedHealth;
    _unsavedTrack = [];
    _unsavedHealth = [];
    try {
      await _store.append(id, track: points, health: samples);
    } catch (_) {
      // Keep them for the next try.
      _unsavedTrack = [...points, ..._unsavedTrack];
      _unsavedHealth = [...samples, ..._unsavedHealth];
    }
  });

  void _listen() {
    _positions = _source.listen(_onPosition);
    _heartRate = _sensor.samples.listen(_onHeartRate);
    if (steps != null) _stepListener = _stepSource.steps.listen(_onSteps);
    _saveTimer = Timer.periodic(_saveEvery, (_) => _save());
  }

  Future<void> _endSensors() async {
    _saveTimer?.cancel();
    await _positions?.cancel();
    await _heartRate?.cancel();
    await _stepListener?.cancel();
    _stepListener = null;
    _positions = null;
    _heartRate = null;
  }

  /// Longer than this nobody waits for Health Connect at the end of a tour. The
  /// next start of the app reads it again.
  static const _healthPatience = Duration(seconds: 8);

  /// Ends the tour, saves it and adds what Health Connect already has. When
  /// saving fails, the tour goes on.
  Future<Tour?> stop() async {
    final tour = _tour;
    if (tour == null || _busy) return null;
    _busy = true;
    notifyListeners();
    try {
      await _endSensors();
      await _save();
      final data = await _store.load(tour.id);
      final finished = await summarizeAside(
        tour.finishedAt(DateTime.now()),
        data?.track ?? const [],
        data?.health ?? const [],
      );
      await _store.saveTour(finished);
      _tour = null;
      await _library.reload();
      final fresh = await _library
          .refreshHealth(tour.id)
          .timeout(_healthPatience, onTimeout: () => null);
      return fresh?.tour ?? finished;
    } catch (_) {
      if (active) _listen();
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> discard() async {
    final tour = _tour;
    if (tour == null || _busy) return;
    _busy = true;
    try {
      await _endSensors();
      await _saving;
      _tour = null;
      _unsavedTrack = [];
      _unsavedHealth = [];
      await _store.deleteTour(tour.id);
      await _library.reload();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
