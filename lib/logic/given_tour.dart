import 'dart:math';

import 'package:latlong2/latlong.dart';

import '../data/tour_store.dart' show newId;
import '../language.dart';
import '../models.dart';
import 'geo.dart';
import 'stats.dart';

/// A line, and the points after which nobody knows the way to the next one.
typedef TourLine = ({List<LatLng> points, Set<int> gaps});

/// A tour from elsewhere: a GPX file or a signposted way. The app guides along
/// its line instead of looking for a way of its own.
class GivenTour {
  GivenTour({
    required this.name,
    required this.sport,
    required this.points,
    List<double?>? elevations,
    this.gaps = const {},
    this.missing = 0,
    this.loose = false,
    this.back,
    this.facts,
    this.fileId,
  }) : elevations = elevations ?? List.filled(points.length, null);

  /// The line of a route that was saved.
  GivenTour.of(PlannedRoute route)
    : this(
        name: route.name,
        sport: route.sport,
        points: route.points,
        elevations: route.heights.isEmpty ? null : route.heights,
        loose: route.loose,
        facts: route.facts,
        fileId: route.isFromFile ? route.id : null,
      );

  /// The way of a finished tour, to do it again. Null when it is too short to
  /// be one.
  static GivenTour? repeat(TourData data) {
    final points = <LatLng>[];
    final elevations = <double?>[];
    final gaps = <int>{};
    final stats = TrackStats(data.tour.sport);
    for (final stretch in data.tour.pauses.split(data.track, (p) => p.time)) {
      stats.newStretch();
      final exact = [
        for (final p in stretch)
          if ((p.accuracy ?? 0) <= TrackStats.maxAccuracy) p,
      ];
      final heights = <double?>[];
      for (final p in exact) {
        stats.add(p);
        heights.add(p.elevation == null ? null : stats.elevation);
      }
      if (exact.isEmpty) continue;
      // Usually a pause ends where it began.
      if (points.isNotEmpty &&
          distanceBetween(points.last, exact.first.position) > 50) {
        gaps.add(points.length - 1);
      }
      final line = [for (final p in exact) p.position];
      for (final i in simplifiedIndexes(line, 3)) {
        points.add(line[i]);
        elevations.add(heights[i]);
      }
    }
    if (points.length < 2 || lengthOf(points) < _shortest) return null;
    return GivenTour(
      name: data.tour.name,
      sport: data.tour.sport,
      points: points,
      elevations: elevations,
      gaps: gaps,
    );
  }

  final String name;
  final Sport sport;
  final List<LatLng> points;

  /// Metres above sea level at each point, null where unknown.
  final List<double?> elevations;

  /// Nobody knows the way between these points and the ones after them.
  final Set<int> gaps;

  /// Metres of the way that hang together with nothing and were left out.
  final double missing;

  /// Only single places on the way are known, not its line.
  final bool loose;

  /// The line for the other direction, where that is another one.
  final TourLine? back;

  /// Of a signposted way.
  final WayFacts? facts;

  /// Of a tour from a GPX file. The same file has the same one, so the app
  /// keeps the tour under it. A part of it or its other direction has none.
  final String? fileId;

  late final double length = lengthOf(points);
  late final bool isLoop = closesLoop(points);

  GivenTour _with(
    List<LatLng> points,
    List<double?> elevations,
    Set<int> gaps, {
    Sport? sport,
    TourLine? back,
    WayFacts? facts,
    String? fileId,
  }) => GivenTour(
    name: name,
    sport: sport ?? this.sport,
    points: points,
    elevations: elevations,
    gaps: gaps,
    missing: missing,
    loose: loose,
    back: back,
    facts: facts ?? this.facts,
    fileId: fileId,
  );

  GivenTour withSport(Sport sport) =>
      _with(points, elevations, gaps, sport: sport, back: back, fileId: fileId);

  GivenTour withFacts(WayFacts facts) =>
      _with(points, elevations, gaps, back: back, facts: facts, fileId: fileId);

  GivenTour get reversed => switch (back) {
    final back? => _with(
      back.points,
      List.filled(back.points.length, null),
      back.gaps,
      back: (points: points, gaps: gaps),
    ),
    null => _with(points.reversed.toList(), elevations.reversed.toList(), {
      for (final g in gaps) points.length - 2 - g,
    }),
  };

  /// Metres from [position] to the nearest place of the tour.
  double distanceFrom(LatLng position) => _nearest(position).distance;

  ({double distance, int segment, double fraction}) _nearest(LatLng position) {
    var best = (distance: double.infinity, segment: 0, fraction: 0.0);
    for (var i = 0; i < points.length - 1; i++) {
      final hit = projectOnSegment(position, points[i], points[i + 1]);
      if (hit.distance < best.distance) {
        best = (distance: hit.distance, segment: i, fraction: hit.fraction);
      }
    }
    return best;
  }

  /// The tour from its place nearest to [position]. A loop stays complete and
  /// ends there again. Another way loses the part before.
  GivenTour enteredAt(LatLng position) {
    final (distance: _, segment: i, fraction: t) = _nearest(position);
    final (a, b) = (points[i], points[i + 1]);
    final entry = placeBetween(a, b, t);
    final (up, down) = (elevations[i], elevations[i + 1]);
    final height = up == null || down == null ? null : up + (down - up) * t;
    // The last point of a closed loop is the first one again.
    final skip = isLoop && points.first == points.last ? 1 : 0;
    final before = isLoop ? i + 1 : 0;
    final rest = points.length - i - 1 - skip;
    final result = _with(
      [
        entry,
        ...points.skip(i + 1).take(rest),
        ...points.take(before),
        if (isLoop) entry,
      ],
      [
        height,
        ...elevations.skip(i + 1).take(rest),
        ...elevations.take(before),
        if (isLoop) height,
      ],
      {
        for (final g in gaps)
          if (g >= i) g - i else if (isLoop) g + rest + 1,
        if (isLoop && gaps.contains(i)) rest + before,
      },
    );
    return result.length < _shortest ? this : result;
  }

  static const _shortest = 200.0;

  /// From one point to another, without a gap in between.
  GivenTour part(int from, int to) => _with(
    points.sublist(from, to + 1),
    elevations.sublist(from, to + 1),
    const {},
  );

  /// Splits the tour at its gaps and after [limit] metres.
  List<GivenTour> pieces(double limit) {
    final result = <GivenTour>[];
    var from = 0;
    var metres = 0.0;
    void cut(int to) {
      if (to > from) {
        result.add(part(from, to));
      }
      metres = 0;
    }

    for (var i = 0; i < points.length - 1; i++) {
      if (gaps.contains(i)) {
        cut(i);
        from = i + 1;
        continue;
      }
      metres += distanceBetween(points[i], points[i + 1]);
      if (metres >= limit) {
        cut(i + 1);
        from = i + 1;
      }
    }
    cut(points.length - 1);
    return result;
  }
}

double lengthOf(List<LatLng> points) {
  var sum = 0.0;
  for (var i = 1; i < points.length; i++) {
    sum += distanceBetween(points[i - 1], points[i]);
  }
  return sum;
}

/// Whether [line] never leaves [way] by more than a few steps. Checked every
/// 50 metres. To ask several times, simplify the way before and say so.
bool staysNear(
  List<LatLng> line,
  List<LatLng> way, {
  bool isSimplified = false,
}) {
  const limit = 35.0;
  final rough = isSimplified ? way : simplify(way, 3);
  var last = 0;
  bool near(LatLng p) {
    // Both lead the same way, so the search goes on where it last ended.
    for (var k = 0; k < rough.length - 1; k++) {
      final i = (last + k) % (rough.length - 1);
      if (projectOnSegment(p, rough[i], rough[i + 1]).distance <= limit) {
        last = i;
        return true;
      }
    }
    return false;
  }

  var metres = double.infinity;
  for (var i = 0; i < line.length; i++) {
    if (i > 0) metres += distanceBetween(line[i - 1], line[i]);
    if (metres < 50) continue;
    metres = 0;
    if (!near(line[i])) return false;
  }
  return near(line.last);
}

/// Whether a way ends where it begins.
bool closesLoop(List<LatLng> points) =>
    points.length > 2 &&
    distanceBetween(points.first, points.last) <= 100 &&
    lengthOf(points) > 500;

/// Small ups and downs, in metres, are mostly errors of the measurement and do
/// not count.
const climbThreshold = 4.0;

/// Metres up and down. Null without a height at every point.
({double up, double down})? climbOf(List<double?> elevations) {
  var up = 0.0;
  var down = 0.0;
  double? base;
  for (final e in elevations) {
    if (e == null) return null;
    base ??= e;
    if ((e - base).abs() < climbThreshold) continue;
    if (e > base) {
      up += e - base;
    } else {
      down += base - e;
    }
    base = e;
  }
  return base == null ? null : (up: up, down: down);
}

/// Bends of at least this many degrees count as a turn.
const _bend = 50.0;

/// How far before and after a point its direction is measured, in metres.
const _reach = 25.0;

/// The change of direction at a point, right is positive.
double _bendAt(List<LatLng> points, int index) {
  LatLng at(int step) {
    var i = index;
    while (i + step >= 0 &&
        i + step < points.length &&
        distanceBetween(points[index], points[i]) < _reach) {
      i += step;
    }
    return points[i];
  }

  final (before, after) = (at(-1), at(1));
  if (before == points[index] || after == points[index]) return 0;
  final change =
      bearingBetween(points[index], after) -
      bearingBetween(before, points[index]);
  return (change + 540) % 360 - 180;
}

Turn? _turnAt(List<LatLng> points, int index) {
  final bend = _bendAt(points, index);
  if (bend.abs() < _bend) return null;
  return Turn(index, switch (bend) {
    > 165 || < -165 => TurnKind.uTurn,
    > 115 => TurnKind.sharpRight,
    > 0 => TurnKind.right,
    < -115 => TurnKind.sharpLeft,
    _ => TurnKind.left,
  });
}

/// Turns taken only from the shape of a line. Bends of the way look the same
/// as junctions, so this is the way out when no better hints are known.
List<Turn> turnsAlong(List<LatLng> points) {
  final result = <Turn>[];
  var best = 0.0;
  var sinceLast = 0.0;
  for (var i = 1; i < points.length - 1; i++) {
    sinceLast += distanceBetween(points[i - 1], points[i]);
    final turn = _turnAt(points, i);
    if (turn == null) continue;
    final bend = _bendAt(points, i).abs();
    // Several points of the same bend: the sharpest one counts.
    if (result.isNotEmpty && sinceLast < 2 * _reach) {
      if (bend > best) {
        result.last = turn;
        best = bend;
        sinceLast = 0;
      }
      continue;
    }
    result.add(turn);
    best = bend;
    sinceLast = 0;
  }
  return result;
}

/// A route from nothing but the line of [tour].
PlannedRoute plainRoute(GivenTour tour, {String? id}) {
  final climb = climbOf(tour.elevations);
  return PlannedRoute(
    id: id ?? newId(),
    name: tour.name,
    sport: tour.sport,
    created: DateTime.now(),
    start: Place(tr('Beginn der Tour', 'Start of the tour'), tour.points.first),
    destination: Place(tour.name, tour.points.last),
    points: tour.points,
    heights: tour.elevations.nonNulls.isEmpty ? const [] : tour.elevations,
    turns: turnsAlong(tour.points),
    distance: tour.length,
    duration: tour.sport == Sport.hiking
        ? hikingTime(
            distance: tour.length,
            up: climb?.up ?? 0,
            down: climb?.down ?? 0,
          )
        // 18 km/h, and an hour more for every 600 m of climbing.
        : Duration(seconds: (tour.length / 5 + (climb?.up ?? 0) * 6).round()),
    ascent: climb?.up ?? 0,
    pathShare: 0,
    busyShare: 0,
    preferPaths: true,
    given: true,
    loose: tour.loose,
    facts: tour.facts,
  );
}

/// GPS and maps disagree about heights by many metres. Lifts the [parts] that
/// are a bare line, so that they meet the others without a step.
List<PlannedRoute> levelHeights(List<PlannedRoute> parts) {
  bool isBare(PlannedRoute p) => p.sections.isEmpty;
  double? end(int i, double? Function(List<double?>) of) =>
      i < 0 || i >= parts.length || isBare(parts[i])
      ? null
      : of(parts[i].heights);
  return [
    for (final (i, part) in parts.indexed)
      () {
        final own = part.heights;
        final (first, last) = (own.firstOrNull, own.lastOrNull);
        if (!isBare(part) || first == null || last == null) return part;
        final before = end(i - 1, (h) => h.lastOrNull);
        final after = end(i + 1, (h) => h.firstOrNull);
        final atStart = before == null ? null : before - first;
        final atEnd = after == null ? null : after - last;
        final from = atStart ?? atEnd;
        final to = atEnd ?? atStart;
        if (from == null || to == null) return part;
        return part.copyWith(
          heights: [
            for (final (k, h) in own.indexed)
              h == null ? null : h + from + (to - from) * k / (own.length - 1),
          ],
        );
      }(),
  ];
}

/// Puts routes together that follow one another. The result keeps its line
/// when the user leaves it.
PlannedRoute joinRoutes(
  List<PlannedRoute> parts, {
  required String id,
  required String name,
  required Place destination,
  List<Via> vias = const [],
  WayFacts? facts,
}) {
  final points = <LatLng>[];
  final heights = <double?>[];
  final turns = <Turn>[];
  final sections = <WaySection>[];
  final seams = <int>[];
  for (final part in parts) {
    final joined =
        points.isNotEmpty &&
        distanceBetween(points.last, part.points.first) < 1;
    final offset = joined ? points.length - 1 : points.length;
    if (points.isNotEmpty) seams.add(offset);
    points.addAll(joined ? part.points.skip(1) : part.points);
    final known = part.heights.isEmpty
        ? List<double?>.filled(part.points.length, null)
        : part.heights;
    heights.addAll(joined ? known.skip(1) : known);
    turns.addAll([
      for (final t in part.turns)
        Turn(t.pointIndex + offset, t.kind, roundaboutExit: t.roundaboutExit),
    ]);
    sections.addAll([
      for (final s in part.sections)
        WaySection(
          s.from + offset,
          s.to + offset,
          way: s.way,
          ground: s.ground,
          metres: s.metres,
        ),
    ]);
  }
  // No part knows about a turn where it meets the next one.
  for (final seam in seams) {
    if (turns.any((t) => t.pointIndex == seam)) continue;
    if (_turnAt(points, seam) case final turn?) turns.add(turn);
  }
  turns.sort((a, b) => a.pointIndex.compareTo(b.pointIndex));
  final distance = parts.fold(0.0, (sum, p) => sum + p.distance);
  // Nothing is known about the ways of a bare line.
  final known = parts.where((p) => p.sections.isNotEmpty);
  final knownDistance = known.fold(0.0, (sum, p) => sum + p.distance);
  double share(double Function(PlannedRoute) of) => knownDistance == 0
      ? 0
      : known.fold(0.0, (sum, p) => sum + of(p) * p.distance) / knownDistance;
  return PlannedRoute(
    id: id,
    name: name,
    sport: parts.first.sport,
    created: DateTime.now(),
    start: parts.first.start,
    destination: destination,
    points: points,
    heights: heights.nonNulls.isEmpty ? const [] : heights,
    turns: turns,
    distance: distance,
    duration: parts.fold(Duration.zero, (sum, p) => sum + p.duration),
    ascent: parts.fold(0.0, (sum, p) => sum + p.ascent),
    pathShare: share((p) => p.pathShare),
    busyShare: share((p) => p.busyShare),
    preferPaths: true,
    vias: vias,
    sections: sections,
    given: true,
    grade: parts.fold(0, (most, p) => p.grade > most ? p.grade : most),
    facts: facts,
  );
}

/// The part of [route] between two of its points. Time and ascent are shared
/// out by distance.
PlannedRoute sliceRoute(PlannedRoute route, int from, int to) {
  final points = route.points.sublist(from, to + 1);
  final distance = lengthOf(points);
  final whole = lengthOf(route.points);
  final share = whole == 0 ? 0.0 : distance / whole;
  return PlannedRoute(
    id: route.id,
    name: route.name,
    sport: route.sport,
    created: route.created,
    start: Place(route.start.name, points.first),
    destination: Place(route.destination.name, points.last),
    points: points,
    heights: route.heights.isEmpty
        ? const []
        : route.heights.sublist(from, to + 1),
    turns: [
      for (final t in route.turns)
        if (t.pointIndex >= from && t.pointIndex <= to)
          Turn(t.pointIndex - from, t.kind, roundaboutExit: t.roundaboutExit),
    ],
    distance: distance,
    duration: route.duration * share,
    ascent: route.ascent * share,
    pathShare: route.pathShare,
    busyShare: route.busyShare,
    preferPaths: route.preferPaths,
    bike: route.bike,
    sections: [
      for (final s in route.sections)
        if (s.to > from && s.from < to)
          WaySection(
            (s.from < from ? from : s.from) - from,
            (s.to > to ? to : s.to) - from,
            way: s.way,
            ground: s.ground,
            metres: lengthOf(
              route.points.sublist(
                s.from < from ? from : s.from,
                (s.to > to ? to : s.to) + 1,
              ),
            ).round(),
          ),
    ],
    given: route.given,
    grade: route.grade,
  );
}

/// Walking time after the German standard DIN 33466: 4 km/h on the flat, 300 m
/// up or 500 m down per hour. The smaller of both times counts half. Without
/// breaks. Distances in metres.
Duration hikingTime({
  required double distance,
  required double up,
  required double down,
}) {
  final flat = distance / 4000;
  final climb = max(up, 0) / 300 + max(down, 0) / 500;
  return Duration(
    seconds: ((max(flat, climb) + min(flat, climb) / 2) * 3600).round(),
  );
}
