import 'dart:math';

import 'package:latlong2/latlong.dart';

const _earthRadius = 6371008.8;
const _degree = pi / 180;

/// Distance in metres. latlong2's own calculator rounds to whole metres, which
/// adds up over thousands of GPS points.
double distanceBetween(LatLng a, LatLng b) {
  final dLat = (b.latitude - a.latitude) * _degree;
  final dLon = (b.longitude - a.longitude) * _degree;
  final h =
      pow(sin(dLat / 2), 2) +
      cos(a.latitude * _degree) *
          cos(b.latitude * _degree) *
          pow(sin(dLon / 2), 2);
  return 2 * _earthRadius * asin(min(1, sqrt(h)));
}

/// Direction from [a] to [b] in degrees, 0 is north.
double bearingBetween(LatLng a, LatLng b) {
  final dLon = (b.longitude - a.longitude) * _degree;
  final latA = a.latitude * _degree;
  final latB = b.latitude * _degree;
  final y = sin(dLon) * cos(latB);
  final x = cos(latA) * sin(latB) - sin(latA) * cos(latB) * cos(dLon);
  return (atan2(y, x) / _degree + 360) % 360;
}

/// The place on the straight line from [a] to [b], 0 is [a] and 1 is [b].
LatLng placeBetween(LatLng a, LatLng b, double part) => LatLng(
  a.latitude + (b.latitude - a.latitude) * part,
  a.longitude + (b.longitude - a.longitude) * part,
);

/// The place that lies [metres] after the start of [way].
LatLng placeAlong(List<LatLng> way, double metres) {
  var rest = metres;
  for (var i = 1; i < way.length; i++) {
    final step = distanceBetween(way[i - 1], way[i]);
    if (rest <= step) {
      return placeBetween(way[i - 1], way[i], step == 0 ? 0 : rest / step);
    }
    rest -= step;
  }
  return way.last;
}

/// The direction in which a way starts. Its very first metres often lead across
/// a junction or a yard and say little.
double startBearing(List<LatLng> way) {
  if (way.length < 2) return 0;
  final ahead = way.firstWhere(
    (p) => distanceBetween(way.first, p) >= 20,
    orElse: () => way.last,
  );
  return bearingBetween(way.first, ahead);
}

/// A position less exact than this, in metres, does not come from GPS but from
/// the mobile network or from earlier. Phones report such ones first.
const roughAccuracy = 100.0;

/// Whether [now] is a movement away from [shown], and not just GPS that is
/// still finding its place. In its first seconds it jumps by dozens of metres,
/// and a rough position can be wrong by more than it admits.
bool isMovement(LatLng? shown, LatLng now, double? accuracy) {
  final error = accuracy ?? 0;
  if (shown == null || error <= 20) return true;
  return distanceBetween(shown, now) >
      (error > roughAccuracy ? 3 * error : error);
}

/// The direction at the top of the map. Single readings of GPS can point
/// anywhere, above all at the start. So a big turn has to be confirmed by the
/// next reading, or the map would spin there and back.
class SteadyHeading {
  SteadyHeading(this.degrees);
  double degrees;
  double? _doubtful;

  static const _bigTurn = 45;

  void add(double reading) {
    final doubtful = _doubtful;
    if (_between(degrees, reading) < _bigTurn ||
        doubtful != null && _between(doubtful, reading) < _bigTurn) {
      degrees = reading;
      _doubtful = null;
    } else {
      _doubtful = reading;
    }
  }

  static double _between(double a, double b) =>
      ((a - b + 540) % 360 - 180).abs();
}

/// Nearest point to [p] on the segment from [a] to [b]: its distance from [p]
/// and how far along the segment it lies (0 to 1).
({double distance, double fraction}) projectOnSegment(
  LatLng p,
  LatLng a,
  LatLng b,
) {
  // A flat projection around p is accurate enough for route segments.
  final scaleX = _earthRadius * _degree * cos(p.latitude * _degree);
  const scaleY = _earthRadius * _degree;
  final ax = (a.longitude - p.longitude) * scaleX;
  final ay = (a.latitude - p.latitude) * scaleY;
  final dx = (b.longitude - a.longitude) * scaleX;
  final dy = (b.latitude - a.latitude) * scaleY;
  final length2 = dx * dx + dy * dy;
  final t = length2 == 0
      ? 0.0
      : (-(ax * dx + ay * dy) / length2).clamp(0.0, 1.0);
  final x = ax + t * dx;
  final y = ay + t * dy;
  return (distance: sqrt(x * x + y * y), fraction: t);
}

/// A rough shape of the way for a small picture, at most [limit] points.
List<LatLng> outline(List<LatLng> points, {int limit = 60}) {
  var tolerance = 5.0;
  var result = simplify(points, tolerance);
  while (result.length > limit) {
    tolerance *= 2;
    result = simplify(result, tolerance);
  }
  return result;
}

/// Leaves out points that lie at most [tolerance] metres beside the line
/// between their neighbours.
List<LatLng> simplify(List<LatLng> points, double tolerance) => [
  for (final i in simplifiedIndexes(points, tolerance)) points[i],
];

/// Indexes of the points that [simplify] keeps (Douglas-Peucker).
List<int> simplifiedIndexes(List<LatLng> points, double tolerance) {
  if (points.length < 3) return [for (var i = 0; i < points.length; i++) i];
  final keep = List.filled(points.length, false);
  keep[0] = keep[points.length - 1] = true;
  final open = [(0, points.length - 1)];
  while (open.isNotEmpty) {
    final (from, to) = open.removeLast();
    var farthest = 0.0;
    var index = -1;
    for (var i = from + 1; i < to; i++) {
      final d = projectOnSegment(points[i], points[from], points[to]).distance;
      if (d > farthest) {
        farthest = d;
        index = i;
      }
    }
    if (farthest <= tolerance) continue;
    keep[index] = true;
    open
      ..add((from, index))
      ..add((index, to));
  }
  return [
    for (var i = 0; i < points.length; i++)
      if (keep[i]) i,
  ];
}
