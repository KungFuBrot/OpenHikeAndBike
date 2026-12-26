import 'dart:math';

import '../models.dart';
import 'chart_data.dart';
import 'geo.dart';
import 'given_tour.dart' show climbThreshold;

/// The heights along a planned route.
class RouteProfile {
  RouteProfile._(
    this.points,
    this._along,
    this._climb, {
    required this.highest,
    required this.descent,
  });

  /// Height over the metres since the start.
  final List<ChartPoint> points;

  /// Metres since the start at each known height, and the climb up to there.
  final List<double> _along;
  final List<double> _climb;

  /// The highest place, in metres above sea level.
  final double highest;

  /// Metres downhill on the whole way.
  final double descent;

  /// Null when too little is known. Routes saved by version 1.8 or older have
  /// no heights.
  static RouteProfile? of(PlannedRoute route) {
    if (route.heights.isEmpty) return null;
    final points = <ChartPoint>[];
    var along = 0.0;
    var known = 0.0;
    for (var i = 0; i < route.points.length; i++) {
      final step = i == 0
          ? 0.0
          : distanceBetween(route.points[i - 1], route.points[i]);
      along += step;
      if (route.heights[i] case final height?) {
        points.add(ChartPoint(along, height));
        known += step;
      }
    }
    if (points.length < 2 || known < along / 2) return null;
    // The planned climb is measured more carefully than the single heights, so
    // these only share it out.
    final climbs = _climbs([for (final p in points) p.y]);
    final share = climbs.last == 0 ? 0.0 : route.ascent / climbs.last;
    final thin = thinOut(points);
    return RouteProfile._(
      // Averages would begin and end a little inside the way.
      [points.first, ...thin.sublist(1, thin.length - 1), points.last],
      [for (final p in points) p.x],
      [for (final c in climbs) c * share],
      highest: points.map((p) => p.y).reduce(max),
      descent: max(0, route.ascent - (points.last.y - points.first.y)),
    );
  }

  /// Metres climbed up to each of [heights].
  static List<double> _climbs(List<double> heights) {
    final result = <double>[];
    var sum = 0.0;
    var base = heights.first;
    for (final h in heights) {
      if ((h - base).abs() >= climbThreshold) {
        if (h > base) sum += h - base;
        base = h;
      }
      result.add(sum);
    }
    return result;
  }

  /// Metres still to climb after [along] metres.
  double climbAfter(double along) {
    final next = _along.indexWhere((x) => x >= along);
    return next < 0 ? 0 : _climb.last - _climb[next];
  }
}
