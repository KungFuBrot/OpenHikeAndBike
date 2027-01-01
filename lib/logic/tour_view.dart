import 'dart:math';

import 'package:flutter/foundation.dart' show compute;
import 'package:latlong2/latlong.dart';

import '../models.dart';
import 'chart_data.dart';
import 'effort.dart';
import 'geo.dart';
import 'stats.dart';

/// Everything the page of a tour shows, calculated once and small enough to
/// draw quickly. A tour of some hours has tens of thousands of points.
class TourView {
  const TourView({
    required this.tour,
    required this.line,
    required this.breaks,
    required this.heart,
    required this.speed,
    required this.elevation,
    required this.power,
    required this.descent,
    required this.highest,
    required this.averagePower,
    required this.maxPower,
    required this.steps,
    required this.oxygen,
  });

  final Tour tour;

  /// The way, without points that nobody would see.
  final List<LatLng> line;

  /// Points of [line] after which there was a pause.
  final Set<int> breaks;

  /// Over the time without the pauses, like everything else over time.
  final List<ChartPoint> heart;

  /// Kilometres per hour over time.
  final List<ChartPoint> speed;

  /// Height over the way, not over time: a rest is no plateau.
  final List<ChartPoint> elevation;
  final List<ChartPoint> power;
  final double descent;
  final double? highest;
  final double? averagePower;

  /// Only known when a smart trainer has measured the power.
  final double? maxPower;
  final double? steps;
  final double? oxygen;

  static TourView of(TourData data, Body body) {
    final tour = data.tour;
    final pauses = tour.pauses;
    double seconds(DateTime t) =>
        (t.difference(tour.start) - pauses.between(tour.start, t))
            .inMilliseconds /
        1000;

    final speed = <ChartPoint>[];
    final elevation = <ChartPoint>[];
    final line = <LatLng>[];
    final breaks = <int>{};
    final stats = TrackStats(tour.sport);
    final stretches = pauses.split(data.track, (p) => p.time);
    for (final stretch in stretches) {
      stats.newStretch();
      if (line.isNotEmpty) breaks.add(line.length - 1);
      line.addAll(simplify([for (final p in stretch) p.position], 2));
      TrackPoint? previous;
      for (final p in stretch) {
        final before = stats.distance;
        stats.add(p);
        if (p.elevation case final e?
            when elevation.isEmpty || stats.distance > before) {
          elevation.add(ChartPoint(stats.distance, e));
        }
        final last = previous;
        previous = p;
        if (last == null) continue;
        final dt = p.time.difference(last.time).inMilliseconds / 1000;
        if (dt <= 0) continue;
        final value =
            p.speed ?? distanceBetween(last.position, p.position) / dt;
        if (value < 35) speed.add(ChartPoint(seconds(p.time), value * 3.6));
      }
    }
    final measured = [
      for (final p in data.track)
        if (p.power case final watts? when !pauses.cover(p.time))
          ChartPoint(seconds(p.time), watts),
    ];
    final cycling = tour.sport == Sport.cycling && measured.isEmpty;
    List<PowerStretch> power([
      Duration stretch = const Duration(seconds: 30),
    ]) => [
      if (cycling)
        for (final part in stretches)
          ...estimatePower(part, body, stretch: stretch),
    ];
    return TourView(
      tour: tour,
      line: line,
      breaks: breaks,
      heart: thinOut([
        for (final s in mergeHeartRate(data.health))
          if (!pauses.cover(s.time)) ChartPoint(seconds(s.time), s.value),
      ]),
      speed: thinOut(speed),
      elevation: thinOut(elevation),
      power: thinOut([
        ...measured,
        for (final p in power(const Duration(minutes: 1)))
          ChartPoint(seconds(p.time), p.watts),
      ]),
      descent: stats.descent,
      highest: stats.highest,
      averagePower: tour.power ?? meanPower(power()),
      maxPower: measured.isEmpty ? null : measured.map((p) => p.y).reduce(max),
      steps: amountWithin(
        data.health,
        HealthKind.steps,
        tour.start,
        tour.end ?? tour.start,
        pauses,
      ),
      oxygen: data.health
          .where((s) => s.kind == HealthKind.oxygen)
          .lastOrNull
          ?.value,
    );
  }
}

/// More points than this are worth the trip to another isolate, which keeps
/// animations smooth in the meantime.
const _large = 4000;

Future<TourView> calculateTourView(TourData data, Body body) async =>
    data.track.length + data.health.length < _large
    ? TourView.of(data, body)
    : compute(_view, (data, body));

TourView _view((TourData, Body) input) => TourView.of(input.$1, input.$2);

/// [summarize], for long tours in another isolate.
Future<Tour> summarizeAside(
  Tour tour,
  List<TrackPoint> track,
  List<HealthSample> health,
) async => track.length + health.length < _large
    ? summarize(tour, track, health)
    : compute(_summary, TourData(tour, track, health));

Tour _summary(TourData data) => summarize(data.tour, data.track, data.health);
