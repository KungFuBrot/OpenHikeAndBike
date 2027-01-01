import 'dart:math';

import '../models.dart';
import 'geo.dart';

/// Adds up distance, moving time and ascent point by point. The same code runs
/// live during a recording and over a complete track.
class TrackStats {
  TrackStats([this.sport = Sport.cycling]);

  final Sport sport;
  double distance = 0;
  Duration moving = Duration.zero;
  double ascent = 0;
  double descent = 0;

  /// Highest speed held for at least three fixes, so that a single GPS jump
  /// does not count. Never below the average, which is measured differently.
  double get maxSpeed => max(_topSpeed, averageSpeed);
  double _topSpeed = 0;
  double? lowest;
  double? highest;

  /// Mean of the measured watts while moving, null when nothing measured them.
  double? get power => _powered == 0 ? null : _work / _powered;

  /// Sum of watts times milliseconds, and the milliseconds.
  double _work = 0;
  int _powered = 0;

  /// Height at the last point, without the noise of GPS.
  double? get elevation => _smoothed;

  /// Metres per second while moving.
  double get averageSpeed =>
      moving.inSeconds == 0 ? 0 : distance * 1000 / moving.inMilliseconds;

  TrackPoint? _anchor;
  TrackPoint? _previous;
  double? _rawElevation;
  double? _smoothed;
  double? _climbBase;
  double? _dropBase;
  final _speeds = <double>[];
  final _recent = <TrackPoint>[];

  /// Fixes worse than this are kept in the track but not measured.
  static const maxAccuracy = 35.0;

  /// GPS wanders while standing still. Movement counts from this many metres.
  static const _minStep = 4.0;
  static const _maxPlausibleSpeed = 35.0;
  static const _maxGap = Duration(seconds: 30);

  /// GPS elevation is noisy, so only climbs of at least this height count.
  static const _climbThreshold = 4.0;
  static const _elevationJump = 20.0;

  void add(TrackPoint p) {
    if ((p.accuracy ?? 0) > maxAccuracy) return;
    final previous = _previous;
    final anchor = _anchor;
    if (previous == null || anchor == null) {
      _previous = p;
      _anchor = p;
      _addElevation(p);
      return;
    }
    final dt = p.time.difference(previous.time);
    if (dt <= Duration.zero) return;
    final step = distanceBetween(previous.position, p.position);
    final seconds = dt.inMilliseconds / 1000;
    if (step / seconds > _maxPlausibleSpeed) return;

    final speed = p.speed ?? step / seconds;
    _addSpeed(p);
    if (speed >= sport.minMovingSpeed && dt <= _maxGap) {
      moving += dt;
      if (p.power case final watts?) {
        _work += watts * dt.inMilliseconds;
        _powered += dt.inMilliseconds;
      }
    }

    final fromAnchor = distanceBetween(anchor.position, p.position);
    if (fromAnchor >= _minStep) {
      distance += fromAnchor;
      _anchor = p;
    }
    _previous = p;
    _addElevation(p);
  }

  /// Begins a new stretch after a pause. What lies between the last point and
  /// the next one does not count.
  void newStretch() {
    _anchor = null;
    _previous = null;
    _rawElevation = null;
    _smoothed = null;
    _climbBase = null;
    _dropBase = null;
    _speeds.clear();
    _recent.clear();
  }

  void _addSpeed(TrackPoint p) {
    // Without a speed from the phone, two fixes one second apart are too close:
    // their error would look like speed.
    _recent.add(p);
    while (_recent.length > 2 &&
        p.time.difference(_recent[1].time).inSeconds >= 5) {
      _recent.removeAt(0);
    }
    final from = _recent.first;
    final seconds = p.time.difference(from.time).inMilliseconds / 1000;
    final speed =
        p.speed ??
        (seconds < 5
            ? null
            : distanceBetween(from.position, p.position) / seconds);
    if (speed == null) return;
    _speeds.add(speed);
    if (_speeds.length < 3) return;
    if (_speeds.length > 3) _speeds.removeAt(0);
    _topSpeed = max(_topSpeed, min(_speeds.reduce(min), _maxPlausibleSpeed));
  }

  void _addElevation(TrackPoint p) {
    final elevation = p.elevation;
    if (elevation == null) return;
    // The phone can switch between two height references, about 45 m apart in
    // Germany. Such a jump is not a climb, so measuring starts over.
    if ((elevation - (_rawElevation ?? elevation)).abs() > _elevationJump) {
      _smoothed = null;
      _climbBase = null;
      _dropBase = null;
      lowest = null;
      highest = null;
    }
    _rawElevation = elevation;
    final smoothed = _smoothed == null
        ? elevation
        : _smoothed! + (elevation - _smoothed!) * 0.2;
    _smoothed = smoothed;
    lowest = min(lowest ?? smoothed, smoothed);
    highest = max(highest ?? smoothed, smoothed);
    final drop = _dropBase ??= smoothed;
    if (drop - smoothed >= _climbThreshold) {
      descent += drop - smoothed;
      _dropBase = smoothed;
    } else if (smoothed > drop) {
      _dropBase = smoothed;
    }
    final base = _climbBase ??= smoothed;
    if (smoothed - base >= _climbThreshold) {
      ascent += smoothed - base;
      _climbBase = smoothed;
    } else if (smoothed < base) {
      _climbBase = smoothed;
    }
  }

  static TrackStats of(
    Iterable<TrackPoint> track, [
    Sport sport = Sport.cycling,
    List<Pause> pauses = const [],
  ]) {
    final stats = TrackStats(sport);
    for (final stretch in pauses.split(track, (p) => p.time)) {
      stats.newStretch();
      stretch.forEach(stats.add);
    }
    return stats;
  }
}

/// One heart rate series out of all sources: the Bluetooth sensor wins, and
/// other sources only fill the gaps it leaves.
List<HealthSample> mergeHeartRate(List<HealthSample> samples) {
  final all = samples.where((s) => s.kind == HealthKind.heartRate).toList()
    ..sort((a, b) => a.time.compareTo(b.time));
  final sensor = all.where((s) => s.source == bluetoothSource).toList();
  if (sensor.isEmpty) return all;
  const covered = Duration(seconds: 15);
  final merged = <HealthSample>[];
  var next = 0;
  for (final s in all) {
    if (s.source == bluetoothSource) {
      merged.add(s);
      continue;
    }
    while (next < sensor.length && sensor[next].time.isBefore(s.time)) {
      next++;
    }
    final before = next > 0 ? sensor[next - 1] : null;
    final after = next < sensor.length ? sensor[next] : null;
    final near =
        (before != null && s.time.difference(before.time) <= covered) ||
        (after != null && after.time.difference(s.time) <= covered);
    if (!near) merged.add(s);
  }
  return merged;
}

/// The time from each sample to the next one in milliseconds, with the mean of
/// both values. Nothing counts across one of the [pauses].
Iterable<(int, double)> _steps(
  List<HealthSample> series,
  List<Pause> pauses,
) sync* {
  for (final stretch in pauses.split(series, (s) => s.time)) {
    for (var i = 1; i < stretch.length; i++) {
      final (a, b) = (stretch[i - 1], stretch[i]);
      yield (
        min(b.time.difference(a.time).inMilliseconds, _maxHeartRateStep),
        (a.value + b.value) / 2,
      );
    }
  }
}

/// How long each heart rate lasted, in seconds.
Map<int, int> secondsPerHeartRate(
  List<HealthSample> series, [
  List<Pause> pauses = const [],
]) {
  final millis = <int, int>{};
  for (final (dt, value) in _steps(series, pauses)) {
    millis.update(value.round(), (sum) => sum + dt, ifAbsent: () => dt);
  }
  return {
    for (final MapEntry(:key, :value) in millis.entries)
      if (value >= 500) key: (value / 1000).round(),
  };
}

/// Longer gaps between two samples count only this many milliseconds.
const _maxHeartRateStep = 60000;

/// Mean over time, so dense and sparse stretches of samples count equally.
double? averageOverTime(
  List<HealthSample> series, [
  List<Pause> pauses = const [],
]) {
  if (series.isEmpty) return null;
  var sum = 0.0;
  var weight = 0;
  for (final (dt, value) in _steps(series, pauses)) {
    sum += dt * value;
    weight += dt;
  }
  return weight == 0 ? series.first.value : sum / weight;
}

/// Total of an amount between [from] and [to]. Intervals that only partly
/// overlap count in proportion. Phone and tracker often count the same steps,
/// so only the source with the highest total is used. Time in [pauses] does not
/// count.
double? amountWithin(
  Iterable<HealthSample> samples,
  HealthKind kind,
  DateTime from,
  DateTime to, [
  List<Pause> pauses = const [],
]) {
  final totals = <String, double>{};
  for (final s in samples.where((s) => s.kind == kind)) {
    final end = s.end ?? s.time;
    final length = end.difference(s.time).inMilliseconds;
    var share = 0.0;
    if (length <= 0) {
      if (!s.time.isBefore(from) &&
          !s.time.isAfter(to) &&
          !pauses.cover(s.time)) {
        share = 1;
      }
    } else {
      final a = s.time.isAfter(from) ? s.time : from;
      final b = end.isBefore(to) ? end : to;
      final counts = b.difference(a) - pauses.between(a, b);
      share = max(0, counts.inMilliseconds) / length;
    }
    if (share > 0) {
      totals.update(
        s.source,
        (sum) => sum + s.value * share,
        ifAbsent: () => s.value * share,
      );
    }
  }
  return totals.isEmpty ? null : totals.values.reduce(max);
}

/// Fills in the summary of [tour] from its track and health samples.
Tour summarize(Tour tour, List<TrackPoint> track, List<HealthSample> health) {
  final pauses = tour.pauses;
  final stats = TrackStats.of(track, tour.sport, pauses);
  final heart = [
    for (final s in mergeHeartRate(health))
      if (!pauses.cover(s.time)) s,
  ];
  final end = tour.end ?? tour.start;
  return Tour(
    id: tour.id,
    name: tour.name,
    sport: tour.sport,
    start: tour.start,
    end: tour.end,
    distance: stats.distance,
    moving: stats.moving,
    ascent: stats.ascent,
    maxSpeed: stats.maxSpeed,
    bike: tour.sport == Sport.cycling && !tour.indoor ? tour.bike : null,
    outline: outline([
      for (final p in track)
        if ((p.accuracy ?? 0) <= TrackStats.maxAccuracy) p.position,
    ]),
    averageHeartRate: averageOverTime(heart, pauses),
    maxHeartRate: heart.isEmpty ? null : heart.map((s) => s.value).reduce(max),
    energy:
        amountWithin(
          health,
          HealthKind.activeEnergy,
          tour.start,
          end,
          pauses,
        ) ??
        amountWithin(health, HealthKind.totalEnergy, tour.start, end, pauses),
    heartSeconds: secondsPerHeartRate(heart, pauses),
    pauses: pauses,
    note: tour.note,
    favorite: tour.favorite,
    indoor: tour.indoor,
    power: stats.power,
  );
}

/// Replaces stored samples with freshly read ones, kind by kind. Tracker data
/// reaches Health Connect only after a sync, so a later read is usually more
/// complete. A read that returns less never deletes what is already there.
List<HealthSample> refreshSamples(
  List<HealthSample> stored,
  List<HealthSample> fresh,
) {
  final result = stored.where((s) => isOwnSource(s.source)).toList();
  for (final kind in HealthKind.values) {
    final old = stored
        .where((s) => s.kind == kind && !isOwnSource(s.source))
        .toList();
    final now = fresh.where((s) => s.kind == kind).toList();
    result.addAll(now.length >= old.length ? now : old);
  }
  return result..sort((a, b) => a.time.compareTo(b.time));
}
