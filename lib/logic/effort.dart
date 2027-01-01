import 'dart:math';

import '../language.dart';
import '../models.dart';
import 'geo.dart';

// Rough estimates of what a tour took: power on the bike and calories. They
// need the body weight and are always shown as estimates.

enum Sex {
  female('Weiblich', 'Female'),
  male('Männlich', 'Male'),
  unknown('Keine Angabe', 'Not given');

  const Sex(this._german, this._english);
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
}

/// What the estimates need to know about the user at the time of a tour.
class Body {
  const Body({
    this.weight,
    this.age,
    this.sex = Sex.unknown,
    this.bike = BikeKind.trekking,
    this._bikeWeight,
  });

  /// Kilograms.
  final double? weight;
  final int? age;
  final Sex sex;
  final BikeKind bike;
  final double? _bikeWeight;

  double get bikeWeight => _bikeWeight ?? bike.weight;
}

/// Body mass index from kilograms and centimetres.
double bodyMassIndex(double weight, double height) =>
    weight / pow(height / 100, 2);

/// Calories of a tour from the measured power, otherwise from the heart rate, or
/// from speed and climbing when there is none. Null when the weight is unknown or nothing fits.
double? estimateEnergy(Tour tour, Body body) {
  // Muscles turn about a quarter of their energy into work. So a kilojoule on
  // the pedals costs about a kilocalorie.
  if (tour.power case final watts?) return watts * tour.moving.inSeconds / 1000;
  final weight = body.weight;
  final minutes = tour.duration.inSeconds / 60;
  if (weight == null || minutes <= 0) return null;

  // One kilocalorie per kilogram and hour is spent at rest.
  final rest = weight / 60;
  final age = body.age;
  final heart = tour.heartSeconds ?? const {};
  final covered = heart.values.fold(0, (a, b) => a + b) / 60;
  if (age != null && covered >= minutes / 2) {
    var total = 0.0;
    heart.forEach((bpm, seconds) {
      total += seconds / 60 * max(rest, _energyAt(bpm, weight, age, body.sex));
    });
    // Short gaps in the heart rate count like the rest of the tour.
    return total * minutes / covered;
  }

  final moving = tour.moving.inSeconds / 60;
  final pauses = rest * max(0, minutes - moving);
  switch (tour.sport) {
    case Sport.cycling:
      if (body.bike.hasMotor) return null;
      return _cyclingIntensity(tour.averageSpeed * 3.6) * rest * moving +
          pauses;
    case Sport.hiking:
      // Walking equation of the American College of Sports Medicine: oxygen in
      // millilitres per kilogram for the way, the climb and the time.
      final oxygen = 0.1 * tour.distance + 1.8 * tour.ascent + 3.5 * moving;
      return oxygen * weight / 1000 * 5 + pauses;
  }
}

/// Kilocalories per minute at a heart rate, after Keytel et al. 2005,
/// "Prediction of energy expenditure from heart rate monitoring during
/// submaximal exercise".
double _energyAt(int bpm, double weight, int age, Sex sex) {
  final male = -55.0969 + 0.6309 * bpm + 0.1988 * weight + 0.2017 * age;
  final female = -20.4022 + 0.4472 * bpm - 0.1263 * weight + 0.074 * age;
  return switch (sex) {
        Sex.male => male,
        Sex.female => female,
        Sex.unknown => (male + female) / 2,
      } /
      4.184;
}

/// Multiples of the energy at rest for a cycling speed in km/h, between the
/// steps of the Compendium of Physical Activities.
double _cyclingIntensity(double speed) {
  const steps = [
    (12.0, 4.0),
    (17.6, 6.8),
    (20.8, 8.0),
    (24.0, 10.0),
    (28.0, 12.0),
    (34.0, 15.8),
  ];
  if (speed <= steps.first.$1) return steps.first.$2;
  for (var i = 1; i < steps.length; i++) {
    final (s0, m0) = steps[i - 1];
    final (s1, m1) = steps[i];
    if (speed <= s1) return m0 + (m1 - m0) * (speed - s0) / (s1 - s0);
  }
  return steps.last.$2;
}

/// Mean power over a short stretch.
class PowerStretch {
  const PowerStretch(this.time, this.duration, this.watts);

  /// Middle of the stretch.
  final DateTime time;
  final Duration duration;
  final double watts;
}

/// Estimates the power on the pedals from speed and climbing. Wind, drafting
/// and the surface are unknown, and GPS elevation is noisy, so only means over
/// longer stretches say something. Stops are left out. Empty without a weight,
/// and with a motor.
List<PowerStretch> estimatePower(
  List<TrackPoint> track,
  Body body, {
  Duration stretch = const Duration(seconds: 30),
}) {
  final weight = body.weight;
  if (weight == null || body.bike.hasMotor || track.length < 3) return const [];
  final mass = weight + body.bikeWeight;

  final distance = [0.0];
  for (var i = 1; i < track.length; i++) {
    distance.add(
      distance.last + distanceBetween(track[i - 1].position, track[i].position),
    );
  }
  final height = _smoothHeights(track, distance);

  final result = <PowerStretch>[];
  var from = 0;
  double? speedBefore;
  for (var i = 1; i < track.length; i++) {
    final seconds =
        track[i].time.difference(track[from].time).inMilliseconds / 1000;
    if (seconds < stretch.inMilliseconds / 1000) continue;
    final way = distance[i] - distance[from];
    final speed = way / seconds;
    // A long gap is a pause or lost GPS, not one stretch.
    final usable =
        seconds <= stretch.inSeconds * 2 &&
        speed >= Sport.cycling.minMovingSpeed &&
        speed < 35;
    if (usable) {
      final climb = height[i] - height[from];
      final before = speedBefore ?? speed;
      final work =
          mass * _gravity * climb +
          body.bike.rolling * mass * _gravity * way +
          0.5 * _airDensity * body.bike.dragArea * speed * speed * way +
          0.5 * mass * (speed * speed - before * before);
      result.add(
        PowerStretch(
          track[from].time.add(Duration(milliseconds: (seconds * 500).round())),
          Duration(milliseconds: (seconds * 1000).round()),
          // Downhill the rider rolls: no power, but no negative one either.
          (work / seconds / _drivetrain).clamp(0, 1000),
        ),
      );
    }
    speedBefore = usable ? speed : null;
    from = i;
  }
  return result;
}

const _gravity = 9.81;
const _airDensity = 1.2;

/// Share of the power that arrives at the wheel.
const _drivetrain = 0.96;

/// Mean over time, null when there is nothing.
double? meanPower(List<PowerStretch> stretches) {
  var work = 0.0;
  var time = 0;
  for (final s in stretches) {
    work += s.watts * s.duration.inMilliseconds;
    time += s.duration.inMilliseconds;
  }
  return time == 0 ? null : work / time;
}

/// Power during the last half minute of a running tour.
double? currentPower(List<TrackPoint> track, Body body) {
  if (track.isEmpty) return null;
  // Counted from the end, so that the last stretch is always complete.
  final now = track.last.time;
  var first = track.length - 1;
  while (first > 0 && now.difference(track[first - 1].time).inSeconds <= 90) {
    first--;
  }
  var start = track.length - 1;
  while (start > first && now.difference(track[start].time).inSeconds < 30) {
    start--;
  }
  final recent = track.sublist(first);
  final skip = (now.difference(track[first].time).inSeconds) % 30;
  final aligned = recent.where(
    (p) => p.time.difference(track[first].time).inSeconds >= skip,
  );
  final last = estimatePower(aligned.toList(), body).lastOrNull;
  if (last == null || now.difference(last.time).inSeconds > 40) return null;
  return last.watts;
}

/// Heights as means over 300 m of way, without the jumps between two height
/// references. Zero everywhere when the track has none.
List<double> _smoothHeights(List<TrackPoint> track, List<double> distance) {
  const reach = 150.0;
  final raw = <double>[];
  double? last;
  var offset = 0.0;
  for (final p in track) {
    final e = p.elevation;
    if (e != null) {
      if (last != null && (e - last).abs() > 20) offset += last - e;
      last = e;
    }
    raw.add((last ?? 0) + offset);
  }
  // Before the first height, use the first one.
  final known = track.indexWhere((p) => p.elevation != null);
  for (var i = 0; i < known; i++) {
    raw[i] = raw[known];
  }
  final sums = [0.0];
  for (final v in raw) {
    sums.add(sums.last + v);
  }
  var a = 0;
  var b = 0;
  return [
    for (var i = 0; i < track.length; i++)
      () {
        while (distance[i] - distance[a] > reach) {
          a++;
        }
        while (b < track.length && distance[b] - distance[i] <= reach) {
          b++;
        }
        return (sums[b] - sums[a]) / (b - a);
      }(),
  ];
}
