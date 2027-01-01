import 'dart:async';
import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../config.dart';
import '../data/memory_store.dart';
import '../data/tour_store.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/stats.dart';
import '../models.dart';
import '../services/health_source.dart';
import '../services/heart_rate_sensor.dart';
import '../services/location_source.dart';
import '../services/step_source.dart';
import '../services/trainer.dart';

/// Simulated sensors for trying the app in a browser or without a band.
/// Nothing in here is real health data.

/// A loop through the Tiergarten in Berlin.
const demoLoop = [
  LatLng(52.51630, 13.37770),
  LatLng(52.51545, 13.37200),
  LatLng(52.51450, 13.36300),
  LatLng(52.51452, 13.35010),
  LatLng(52.51220, 13.34450),
  LatLng(52.50960, 13.34900),
  LatLng(52.50930, 13.35900),
  LatLng(52.51020, 13.36900),
  LatLng(52.51200, 13.37640),
  LatLng(52.51630, 13.37770),
];

double _demoHeartRate(DateTime t) {
  final s = t.millisecondsSinceEpoch / 1000;
  return (128 + 14 * sin(s / 97) + 6 * sin(s / 23) + 2 * sin(s / 5))
      .roundToDouble();
}

class DemoSensor implements HeartRateSensor {
  final _states = StreamController<SensorState>.broadcast();
  final _samples = StreamController<HealthSample>.broadcast();
  Timer? _timer;

  @override
  SensorState state = SensorState.off;
  @override
  String? name;
  @override
  Stream<SensorState> get states => _states.stream;
  @override
  Stream<HealthSample> get samples => _samples.stream;

  /// Heartbeats with a little natural variation.
  @override
  Stream<List<int>> get beats => samples.map((s) {
    final t = s.time.millisecondsSinceEpoch / 1000;
    final beat = 60000 / s.value;
    return [
      (beat * (1 + 0.03 * sin(t * 1.7))).round(),
      (beat * (1 - 0.03 * sin(t * 1.3))).round(),
    ];
  });

  void _set(SensorState s) => _states.add(state = s);

  static const _onTheTable = 'demo-not-worn';

  @override
  Future<void> restore() async {}
  @override
  void hurry() {}

  @override
  Stream<List<FoundSensor>> search() async* {
    yield const [];
    await Future<void>.delayed(const Duration(milliseconds: 800));
    yield [
      FoundSensor('demo', tr('Pulsgurt (Demo)', 'Chest strap (demo)')),
      FoundSensor(
        _onTheTable,
        tr('Armband, nicht getragen (Demo)', 'Band, not worn (demo)'),
      ),
    ];
  }

  @override
  Future<void> choose(FoundSensor sensor) async {
    name = sensor.name;
    _set(SensorState.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    _timer?.cancel();
    if (sensor.id == _onTheTable) return _set(SensorState.notWorn);
    _set(SensorState.connected);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      _samples.add(
        HealthSample(
          kind: HealthKind.heartRate,
          time: now,
          value: _demoHeartRate(now),
          source: bluetoothSource,
        ),
      );
    });
  }

  @override
  Future<void> forget() async {
    _timer?.cancel();
    name = null;
    _set(SensorState.off);
  }
}

/// Behaves like a band that last synced a few minutes ago.
class DemoHealth implements HealthSource {
  bool _granted = false;
  static String get _source => tr('Tracker-App (Demo)', 'Tracker app (demo)');
  static String get _device =>
      tr('Fitness-Tracker (Demo)', 'Fitness tracker (demo)');
  static const _syncDelay = Duration(minutes: 7);

  @override
  Future<HealthAccess> access() async =>
      _granted ? HealthAccess.granted : HealthAccess.notGranted;

  @override
  Set<HealthKind> get known => HealthKind.values.toSet();
  @override
  Set<HealthKind> get allowed => _granted ? known : const {};

  @override
  Future<HealthAccess> requestAccess() async {
    _granted = true;
    return HealthAccess.granted;
  }

  @override
  Future<void> install() async {}
  @override
  Future<String> appName(String source) async => source;

  @override
  Future<List<HealthSample>> read(
    Set<HealthKind> kinds,
    DateTime from,
    DateTime to, {
    int? newest,
  }) async {
    if (!_granted) return const [];
    final synced = DateTime.now().subtract(_syncDelay);
    final end = to.isBefore(synced) ? to : synced;
    final result = <HealthSample>[];
    void add(HealthKind kind, double value, Duration ago) {
      if (!kinds.contains(kind)) return;
      result.add(
        HealthSample(
          kind: kind,
          time: end.subtract(ago),
          value: value,
          source: _source,
          device: _device,
        ),
      );
    }

    if (kinds.contains(HealthKind.heartRate)) {
      for (
        var t = from;
        t.isBefore(end);
        t = t.add(const Duration(seconds: 5))
      ) {
        result.add(
          HealthSample(
            kind: HealthKind.heartRate,
            time: t,
            value: _demoHeartRate(t) - 50,
            source: _source,
            device: _device,
          ),
        );
      }
    }
    // One value per night, so that the trends have something to show.
    final nights = newest ?? end.difference(from).inDays;
    for (var n = 0; n < nights; n++) {
      final ago = Duration(days: n, hours: 5);
      add(
        HealthKind.restingHeartRate,
        (57 + n / 22 + 2 * sin(n * 1.7)).roundToDouble(),
        ago,
      );
      add(HealthKind.hrv, 43 - n / 15 + 5 * sin(n * 2.3), ago);
    }
    add(HealthKind.oxygen, 97, const Duration(hours: 6));
    add(HealthKind.skinTemperature, 0.3, const Duration(hours: 6));
    add(HealthKind.vo2Max, 44, const Duration(days: 3));
    add(HealthKind.systolic, 122, const Duration(days: 5));
    add(HealthKind.diastolic, 78, const Duration(days: 5));
    if (kinds.any((k) => k.isSleep)) {
      result.addAll(_sleep(from, end).where((s) => kinds.contains(s.kind)));
    }
    add(HealthKind.respiratoryRate, 14.2, const Duration(hours: 6));
    for (final (kind, perMinute) in [
      (HealthKind.steps, 9.0),
      (HealthKind.activeEnergy, 0.6),
    ]) {
      if (kinds.contains(kind) && end.isAfter(from)) {
        result.add(
          HealthSample(
            kind: kind,
            time: from,
            end: end,
            value: perMinute * end.difference(from).inSeconds / 60,
            source: _source,
          ),
        );
      }
    }
    return result..sort((a, b) => a.time.compareTo(b.time));
  }

  /// Nights with cycles of about 90 minutes: deep sleep mostly early, REM
  /// mostly late.
  static List<HealthSample> _sleep(DateTime from, DateTime to) {
    final result = <HealthSample>[];
    var day = DateTime(to.year, to.month, to.day);
    for (var n = 0; day.isAfter(from); n++) {
      final wake = day.add(Duration(hours: 6, minutes: 30 + (n * 17) % 50));
      final minutes = 410 + (n * 37) % 90;
      final start = wake.subtract(Duration(minutes: minutes));
      day = DateTime(day.year, day.month, day.day - 1);
      if (wake.isAfter(to)) continue;
      void add(HealthKind kind, DateTime a, DateTime b) => result.add(
        HealthSample(
          kind: kind,
          time: a,
          end: b,
          value: b.difference(a).inMinutes.toDouble(),
          source: _source,
        ),
      );
      add(HealthKind.sleep, start, wake);
      var at = start;
      for (var cycle = 0; at.isBefore(wake); cycle++) {
        for (final (kind, length) in [
          (HealthKind.sleepLight, 22 + (n + cycle) % 9),
          (HealthKind.sleepDeep, max(6, 38 - 11 * cycle)),
          (HealthKind.sleepLight, 14 + (n * cycle) % 11),
          (HealthKind.sleepRem, 9 + 8 * cycle),
          (HealthKind.sleepAwake, 2 + (n + 2 * cycle) % 5),
        ]) {
          var end = at.add(Duration(minutes: length));
          if (end.isAfter(wake)) end = wake;
          if (end.isAfter(at)) add(kind, at, end);
          at = end;
        }
      }
    }
    return result;
  }
}

/// Walks with about 110 steps a minute.
class DemoSteps implements StepSource {
  @override
  Future<bool> prepare() async => true;

  @override
  late final Stream<int> steps = Stream.periodic(
    const Duration(milliseconds: 1100),
    (n) => 5000 + 2 * n,
  ).asBroadcastStream();
}

/// Rides along [path] at a steady pace, over and over.
class DemoLocation implements LocationSource {
  List<LatLng> _path = demoLoop;
  double _travelled = 0;
  Sport sport = Sport.cycling;

  double get _speed => sport == Sport.hiking ? 1.3 : 6;

  set path(List<LatLng> value) {
    if (identical(value, _path)) return;
    _path = value;
    _travelled = 0;
  }

  @override
  Future<String?> prepare() async => null;
  @override
  Future<void> requestNotifications() async {}
  @override
  Future<TrackPoint?> current() async => _point(_travelled);
  @override
  Future<TrackPoint?> last() async => _point(_travelled);

  @override
  late final Stream<TrackPoint> positions = _positions();

  Stream<TrackPoint> _positions() {
    Timer? timer;
    late final StreamController<TrackPoint> out;
    out = StreamController<TrackPoint>.broadcast(
      onListen: () => timer = Timer.periodic(const Duration(seconds: 1), (_) {
        _travelled += _speed * demoSpeed;
        out.add(_point(_travelled));
      }),
      onCancel: () => timer?.cancel(),
    );
    return out.stream;
  }

  TrackPoint _point(double travelled, {DateTime? time}) =>
      demoPointOn(_path, travelled, time ?? DateTime.now(), _speed * demoSpeed);
}

TrackPoint demoPointOn(
  List<LatLng> path,
  double travelled,
  DateTime time,
  double speed,
) {
  var rest = travelled;
  for (var i = 0; i < path.length - 1; i++) {
    final length = distanceBetween(path[i], path[i + 1]);
    if (rest <= length && length > 0) {
      final t = rest / length;
      return TrackPoint(
        time: time,
        lat: path[i].latitude + (path[i + 1].latitude - path[i].latitude) * t,
        lon:
            path[i].longitude + (path[i + 1].longitude - path[i].longitude) * t,
        elevation: 36 + 12 * sin(travelled / 700),
        speed: speed,
        accuracy: 4,
        heading: bearingBetween(path[i], path[i + 1]),
      );
    }
    rest -= length;
  }
  return TrackPoint(
    time: time,
    lat: path.last.latitude,
    lon: path.last.longitude,
    elevation: 36,
    speed: 0,
    accuracy: 4,
  );
}

/// A store with simulated tours of the last weeks.
Future<TourStore> demoStore() async {
  final store = MemoryStore();
  final now = DateTime.now();
  for (final (daysAgo, minutes, sport) in [
    (1, 44, Sport.cycling),
    (4, 95, Sport.hiking),
    (6, 32, Sport.cycling),
    (11, 71, Sport.cycling),
    (18, 130, Sport.hiking),
    (20, 38, Sport.cycling),
    (27, 55, Sport.cycling),
    (33, 80, Sport.cycling),
    (39, 48, Sport.cycling),
    (52, 110, Sport.hiking),
    (75, 64, Sport.cycling),
    (103, 90, Sport.cycling),
  ]) {
    final start = DateTime(now.year, now.month, now.day - daysAgo, 15, 12);
    DateTime at(int s) => start.add(Duration(seconds: s));
    final speed = sport == Sport.hiking ? 1.25 : 5.6;
    final track = [
      for (var s = 0; s < minutes * 60; s += 5)
        demoPointOn(
          demoLoop,
          (s * speed) % 5200,
          at(s),
          speed * (1 + 0.2 * sin(s / 40)),
        ),
    ];
    final health = [
      for (var s = 0; s < minutes * 60; s += 5)
        HealthSample(
          kind: HealthKind.heartRate,
          time: at(s),
          value:
              _demoHeartRate(at(s)) +
              (sport == Sport.hiking ? -22 : 24 * sin(s / 600)),
          source: bluetoothSource,
        ),
      HealthSample(
        kind: HealthKind.activeEnergy,
        time: start,
        end: at(minutes * 60),
        value: minutes * (sport == Sport.hiking ? 5.5 : 8.5),
        source: 'Tracker-App (Demo)',
      ),
    ];
    final tour = Tour(
      id: newId(),
      name: tr(
        '${sport.tourLabel} (simuliert)',
        '${sport.tourLabel} (simulated)',
      ),
      sport: sport,
      bike: sport == Sport.hiking
          ? null
          : daysAgo.isEven
          ? BikeKind.gravel
          : BikeKind.trekking,
      start: start,
      end: at(minutes * 60),
    );
    await store.insert(TourData(summarize(tour, track, health), track, health));
  }
  await store.saveRoute(
    plainRoute(
      GivenTour(
        name: tr('Tiergarten-Runde (Demo)', 'Tiergarten loop (demo)'),
        sport: Sport.cycling,
        points: demoLoop,
        elevations: [36, 38, 44, 52, 57, 55, 46, 40, 37, 36],
      ),
      id: '${PlannedRoute.filePrefix}demo',
    ),
  );
  return store;
}

/// Somebody who pedals a little harder uphill.
class DemoTrainer extends Trainer {
  double _gradient = 0;
  int? _target;

  @override
  TrainerState state = TrainerState.off;
  @override
  String? name;
  @override
  String? get problem => null;
  @override
  int get attempt => 0;

  @override
  int get watts {
    if (state != TrainerState.connected) return 0;
    final t = DateTime.now().millisecondsSinceEpoch / 1000;
    final usual = _target ?? 170 + 14 * _gradient;
    return (usual + 6 * sin(t / 3) + 3 * sin(t * 1.3)).round();
  }

  @override
  double? get cadence => state == TrainerState.connected
      ? 84 + 4 * sin(DateTime.now().millisecondsSinceEpoch / 7000)
      : null;

  @override
  Stream<List<FoundSensor>> search() async* {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    yield [const FoundSensor('demo', 'Van Rysel D100 (Demo)')];
  }

  void _set(TrainerState value) {
    state = value;
    notifyListeners();
  }

  @override
  Future<void> connect(FoundSensor trainer) async {
    name = trainer.name;
    _set(TrainerState.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    _set(TrainerState.connected);
  }

  @override
  Future<void> reconnect() async {}

  @override
  void climb(double gradient) {
    _gradient = gradient;
    _target = null;
  }

  @override
  void hold(int watts) => _target = watts;

  @override
  Future<void> release() async {
    name = null;
    _set(TrainerState.off);
  }
}
