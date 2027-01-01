import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../language.dart';
import '../models.dart';
import 'geo.dart';

/// Steeper than this the Van Rysel D100 cannot simulate, in percent.
const maxTrainerGradient = 6.0;

/// A way for the smart trainer: heights and bends in even steps. Either one of
/// the loops of VeloRoom or a planned route.
class IndoorRoute {
  IndoorRoute._({
    required this.name,
    required this.isLoop,
    required this.step,
    required this.gradients,
    required this.curves,
    required this.heights,
    required this.points,
    this.hasHeights = true,
    double? ascent,
  }) {
    for (var i = 0; i < gradients.length; i++) {
      _bearings.add(_bearings.last + curves[i] * step);
      _climbs.add(_climbs.last + max(0, heights[i + 1] - heights[i]));
    }
    // The planned climb is measured more carefully than the single heights, so
    // these only share it out.
    this.ascent = ascent ?? _climbs.last;
    _share = _climbs.last == 0 ? 0 : this.ascent / _climbs.last;
  }

  final String name;

  /// Goes on with the next lap at its end.
  final bool isLoop;

  /// Metres between two entries of the lists.
  final double step;

  /// Percent, one for each step.
  final List<double> gradients;

  /// Change of direction in radians per metre, right is positive.
  final List<double> curves;

  /// Metres, one more than there are steps, like [points].
  final List<double> heights;
  final List<LatLng> points;

  /// False when the route knows too few heights. Then it is ridden flat.
  final bool hasHeights;

  /// Metres climbed on the whole way.
  late final double ascent;

  /// Direction at each step, as the sum of the bends before.
  final _bearings = [0.0];
  final _climbs = [0.0];
  late final double _share;

  double get length => gradients.length * step;

  double _inside(double metres) =>
      isLoop ? metres % length : metres.clamp(0.0, length);

  /// The value of a list with one entry for each step.
  double _between(List<double> values, double metres) {
    // Before the start and after the finish the road is flat and straight.
    if (!isLoop && (metres < 0 || metres >= length)) return 0;
    final at = _inside(metres) / step;
    final i = min(at.floor(), values.length - 1);
    final next = isLoop
        ? (i + 1) % values.length
        : min(i + 1, values.length - 1);
    return values[i] + (values[next] - values[i]) * (at - i);
  }

  /// The value of a list that also knows the end of the last step.
  double _along(List<double> values, double metres) {
    final at = _inside(metres) / step;
    final i = min(at.floor(), values.length - 2);
    return values[i] + (values[i + 1] - values[i]) * (at - i);
  }

  double gradientAt(double metres) => _between(gradients, metres);
  double curveAt(double metres) => _between(curves, metres);
  double heightAt(double metres) => _along(heights, metres);

  /// Radians since the start, which go on growing from lap to lap.
  double bearingAt(double metres) =>
      _along(_bearings, metres) +
      (isLoop ? (metres / length).floor() * _bearings.last : 0);

  LatLng positionAt(double metres) {
    final at = _inside(metres) / step;
    final i = min(at.floor(), points.length - 2);
    return placeBetween(points[i], points[i + 1], at - i);
  }

  /// Metres still to climb, in this lap.
  double climbAfter(double metres) =>
      (_climbs.last - _along(_climbs, metres)) * _share;

  /// Metres to the next top, 0 when it does not go uphill.
  double toTop(double metres) {
    if (gradientAt(metres) < 1) return 0;
    for (var ahead = 0.0; ahead < 9000; ahead += 20) {
      if (gradientAt(metres + ahead) < 0.6) return ahead;
    }
    return 0;
  }

  /// A planned route, smoothed: real corners and the steps of height models
  /// would shake rider and trainer.
  factory IndoorRoute.of(PlannedRoute route) {
    final line = route.points;
    final along = [0.0];
    for (var i = 1; i < line.length; i++) {
      along.add(along.last + distanceBetween(line[i - 1], line[i]));
    }
    final length = along.last;
    final count = max(2, (length / _step).round());
    final step = length / count;

    final known = [
      for (final (i, h) in route.heights.indexed)
        if (h != null) (along[i], h),
    ];
    final hasHeights = known.length > 1;
    final heights = <double>[];
    final points = <LatLng>[];
    var (p, h) = (1, 1);
    for (var i = 0; i <= count; i++) {
      final at = i * step;
      while (p < line.length - 1 && along[p] < at) {
        p++;
      }
      points.add(
        placeBetween(line[p - 1], line[p], _part(at, along[p - 1], along[p])),
      );
      if (!hasHeights) {
        heights.add(known.firstOrNull?.$2 ?? 0);
        continue;
      }
      while (h < known.length - 1 && known[h].$1 < at) {
        h++;
      }
      final (a, low) = known[h - 1];
      final (b, high) = known[h];
      heights.add(low + (high - low) * _part(at, a, b));
    }
    final even = _smooth(_smooth(heights, 6), 4);
    final bends = [0.0];
    for (var i = 1; i < count; i++) {
      final turn =
          bearingBetween(points[i], points[i + 1]) -
          bearingBetween(points[i - 1], points[i]);
      bends.add(((turn + 540) % 360 - 180) * pi / 180 / step);
    }
    return IndoorRoute._(
      name: route.tourName,
      isLoop: false,
      step: step,
      gradients: [
        for (var i = 0; i < count; i++) (even[i + 1] - even[i]) / step * 100,
      ],
      curves: [
        for (final c in _smooth(_smooth(bends, 6), 4))
          c.clamp(-_sharpest, _sharpest),
      ],
      heights: even,
      points: points,
      hasHeights: hasHeights,
      ascent: route.ascent,
    );
  }

  /// A loop out of parts: length in metres, gradient in percent and bend from
  /// -1 (left) to 1 (right).
  factory IndoorRoute._loop(String name, List<(int, double, double)> parts) {
    final raw = <double>[];
    final bends = <double>[];
    for (final (metres, gradient, bend) in parts) {
      for (var i = 0; i < metres / _step; i++) {
        raw.add(gradient);
        bends.add(bend * 0.006);
      }
    }
    final count = raw.length;
    var gradients = _smooth(_smooth(raw, 6, closed: true), 4, closed: true);
    // A loop ends as high as it began.
    final mean = gradients.reduce((a, b) => a + b) / count;
    gradients = [for (final g in gradients) g - mean];
    final steepest = gradients.reduce(max);
    if (steepest > maxTrainerGradient) {
      gradients = [
        for (final g in gradients) g * maxTrainerGradient / steepest,
      ];
    }
    final curves = _smooth(_smooth(bends, 5, closed: true), 4, closed: true);
    final heights = [0.0];
    for (final g in gradients) {
      heights.add(heights.last + g * _step / 100);
    }
    final lowest = heights.reduce(min);
    return IndoorRoute._(
      name: name,
      isLoop: true,
      step: _step,
      gradients: gradients,
      curves: curves,
      heights: [for (final h in heights) h - lowest + 18],
      points: _circle(curves),
    );
  }

  static const _step = 10.0;

  /// The sharpest bend that still looks like a road, in radians per metre.
  static const _sharpest = 0.008;

  static double _part(double at, double from, double to) =>
      to <= from ? 0 : ((at - from) / (to - from)).clamp(0.0, 1.0);

  /// Means over [reach] entries to both sides.
  static List<double> _smooth(
    List<double> values,
    int reach, {
    bool closed = false,
  }) {
    final n = values.length;
    return [
      for (var i = 0; i < n; i++)
        () {
          var sum = 0.0;
          // The same number on both sides, or the ends would be pulled inside.
          final near = closed ? reach : min(reach, min(i, n - 1 - i));
          for (var j = -near; j <= near; j++) {
            sum += values[(i + j + n) % n];
          }
          return sum / (2 * near + 1);
        }(),
    ];
  }

  /// The bends say how the road looks, but do not lead back to the start. So
  /// the map shape is a circle with dents from them, each step equally long.
  static List<LatLng> _circle(List<double> curves) {
    final n = curves.length;
    final total = curves.reduce((a, b) => a + b);
    final line = [const Point(0.0, 0.0)];
    var dent = 0.0;
    for (var i = 0; i < n; i++) {
      final bearing = 2 * pi * i / n + 0.35 * dent;
      line.add(line.last + Point(sin(bearing), cos(bearing)));
      dent += (curves[i] - total / n) * _step;
    }
    final gap = line.last;
    final closed = [for (final (i, p) in line.indexed) p - gap * (i / n)];
    final along = [0.0];
    for (var i = 1; i <= n; i++) {
      along.add(along.last + closed[i].distanceTo(closed[i - 1]));
    }
    final metres = n * _step / along.last;
    var next = 1;
    return [
      for (var i = 0; i <= n; i++)
        () {
          final at = along.last * i / n;
          while (next < n && along[next] < at) {
            next++;
          }
          final from = closed[next - 1];
          final place =
              from +
              (closed[next] - from) * _part(at, along[next - 1], along[next]);
          const degree = 111195.08;
          return LatLng(place.y * metres / degree, place.x * metres / degree);
        }(),
    ];
  }
}

/// The three loops of VeloRoom. They lie nowhere on earth, so their points are
/// around 0° N, 0° E in the ocean.
enum IndoorLoop {
  canal('Kanalrunde', 'Canal loop', 'fast flach', 'almost flat', [
    (900, 0, 0), (500, .6, .5), (700, -.5, 0), (600, .2, -.6), (900, 0, 0), //
    (400, 1.4, .3), (400, -1.4, .3), (900, .2, -.4), (1100, -.2, 0),
    (500, .8, .7), (600, -.6, 0), (500, 0, -.5),
  ]),
  hills('Hügelland', 'Rolling hills', 'kurze Rampen', 'short ramps', [
    (700, 0, 0), (600, 3, .4), (400, 5.4, -.5), (300, 1, 0), //
    (900, -3.6, .6), (600, .4, -.3), (700, 4, .2), (300, 5.8, -.7),
    (400, 0, 0), (1000, -4, .5), (800, .6, -.4), (500, 2.5, .8),
    (600, 5, -.3), (400, 1.5, 0), (1200, -3.8, -.6), (700, .5, .3),
    (500, 4.6, .5), (700, -3, -.4), (700, 0, 0),
  ]),
  pass('Passstraße', 'Mountain pass', 'ein langer Anstieg', 'one long climb', [
    (600, 1, 0), (1200, 3.6, .5), (900, 4.8, -.9), (800, 5.4, .9), //
    (500, 3.2, 0), (900, 5.2, -.9), (900, 5.8, .9), (700, 4.6, -.6),
    (300, 0, 0), (1200, -5, .8), (1000, -4.4, -.9), (1200, -5.2, .9),
    (1000, -4.6, -.8), (1200, -4.8, .7), (1000, -4, -.4), (600, -.6, 0),
  ]);

  const IndoorLoop(
    this._german,
    this._english,
    this._germanText,
    this._englishText,
    this._parts,
  );
  final String _german;
  final String _english;
  final String _germanText;
  final String _englishText;
  final List<(int, double, double)> _parts;

  String get label => tr(_german, _english);

  /// What it is like.
  String get character => tr(_germanText, _englishText);

  static final _known = <(IndoorLoop, String), IndoorRoute>{};

  /// Calculated once for each language, which decides on its name.
  IndoorRoute get route =>
      _known[(this, label)] ??= IndoorRoute._loop(label, _parts);
}

/// Whether a tour was ridden on an [IndoorLoop], which no map can show.
bool isNowhere(Tour tour) {
  final place = tour.outline?.firstOrNull;
  return tour.indoor &&
      (place == null || place.latitude.abs() < 1 && place.longitude.abs() < 1);
}
