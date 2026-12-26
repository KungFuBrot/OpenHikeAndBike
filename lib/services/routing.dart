import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config.dart';
import '../data/tour_store.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/route_tracker.dart';
import '../logic/ways.dart';
import '../models.dart';

class RoutingException implements Exception {
  const RoutingException(this.message);
  final String message;
}

/// BRouter does not know the profile (any more).
class _UnknownProfile extends RoutingException {
  _UnknownProfile()
    : super(
        tr(
          'Der Routendienst hat ein Problem.',
          'The routing service has a problem.',
        ),
      );
}

/// A tour from elsewhere with its turns, climbs, kinds of way and ground.
///
/// `known` are the metres with such details. `problem` tells why there are not
/// more, in words for the user.
typedef TourDetails = ({PlannedRoute route, double known, String? problem});

/// Details that are being looked up, or were a moment ago.
class _Lookup {
  Future<TourDetails?>? result;

  /// Asks the pages that wait for it whether they are still open.
  final wanted = <bool Function()>[];
  bool get isWanted => wanted.any((page) => page());
}

/// Finds places and routes. Both services use OpenStreetMap data.
class RoutingService {
  RoutingService({
    http.Client? client,
    this.retryPause = const Duration(seconds: 2),
    this.loadProfile = _bikeProfile,
  }) : _client = client ?? http.Client();
  final http.Client _client;
  final Duration retryPause;

  /// The app's own rules for bikes, which BRouter follows.
  final Future<String> Function() loadProfile;

  static Future<String> _bikeProfile() =>
      rootBundle.loadString('assets/routing/bike.brf');

  /// Name under which BRouter knows the app's rules. It keeps them for a while.
  String? _profile;

  // Browsers do not let pages set this header.
  static const _headers = kIsWeb
      ? <String, String>{}
      : {'User-Agent': userAgent};

  Future<List<Place>> search(String text, {LatLng? near}) async {
    final body = await _get(
      photonUrl.replace(
        queryParameters: {
          'q': text,
          'lang': language.code,
          'limit': '6',
          if (near != null) ...{
            // Rounded: the exact position is not needed to rank places.
            'lat': near.latitude.toStringAsFixed(2),
            'lon': near.longitude.toStringAsFixed(2),
          },
        },
      ),
    );
    return parsePlaces(body);
  }

  /// The address at [position], or just "a point" when nobody knows it.
  Future<Place> placeAt(LatLng position) async {
    try {
      final found = parsePlaces(
        await _get(
          photonReverseUrl.replace(
            queryParameters: {
              'lang': language.code,
              'lat': position.latitude.toStringAsFixed(5),
              'lon': position.longitude.toStringAsFixed(5),
            },
          ),
          retry: false,
        ).timeout(const Duration(seconds: 3)),
      );
      if (found.firstOrNull case final place?) {
        return Place(place.name, position, detail: place.detail);
      }
    } catch (_) {
      // The point works without a name too.
    }
    return Place(tr('Punkt auf der Karte', 'Point on the map'), position);
  }

  /// Calculates a route that passes [vias] in their order.
  ///
  /// By bike: without [preferPaths] it takes the faster way. With it, BRouter
  /// follows the app's own rules: cycle paths are worth a detour, and the
  /// ground has to suit the [bike].
  Future<PlannedRoute> route(
    Place start,
    Place destination, {
    required bool preferPaths,
    List<Place> vias = const [],
    Sport sport = Sport.cycling,
    BikeKind? bike,
  }) async {
    Future<PlannedRoute> ask(Map<String, String> profile) async => parseRoute(
      await _get(
        brouterUrl.replace(
          queryParameters: {
            'lonlats': [start, ...vias, destination].map(_lonLat).join('|'),
            ...profile,
            'alternativeidx': '0',
            'format': 'geojson',
            'timode': '2',
          },
        ),
      ),
      start: start,
      destination: destination,
      preferPaths: preferPaths,
      vias: vias,
      sport: sport,
      bike: sport == Sport.cycling ? bike : null,
    );
    if (sport == Sport.hiking) {
      return ask({
        'profile': 'hiking-mountain',
        // Nothing harder than T2, "mountain hiking": no exposed paths that
        // need hands or alpine experience.
        'profile:SAC_scale_limit': '2',
        if (preferPaths) 'profile:path_preference': '20',
      });
    }
    if (!preferPaths) return ask({'profile': 'fastbike'});

    final ground = _ground(bike ?? BikeKind.trekking);
    // The second time, because BRouter clears such profiles away now and then.
    for (var i = 0; i < 2; i++) {
      final own = await _ownProfile();
      if (own == null) break;
      try {
        return await ask({'profile': own, ...ground});
      } on _UnknownProfile {
        _profile = null;
      }
    }
    return _withStandardProfiles(ask);
  }

  /// Looks up what the line of a tour from elsewhere does not tell: turns,
  /// climbs, kinds of way and ground. BRouter gets places along the line and
  /// finds the way between them. Where that is not the line itself, the line
  /// stays as it is.
  ///
  /// Two pages that show the same tour share one answer. Null when nobody
  /// [wanted] it any more before it was complete.
  Future<TourDetails?> follow(
    GivenTour tour, {
    required String id,
    bool Function()? wanted,
  }) async {
    final key = (
      tour.name,
      tour.sport,
      Object.hashAll(tour.points),
      Object.hashAll(tour.gaps),
    );
    if (!_lookups.containsKey(key) && _lookups.length >= 10) {
      _lookups.remove(_lookups.keys.first);
    }
    final lookup = _lookups[key] ??= _Lookup();
    lookup.wanted.add(wanted ?? () => true);
    var isComplete = false;
    try {
      final found = await (lookup.result ??= _lookUp(tour, lookup));
      if (found == null) return null;
      isComplete = found.problem == null;
      return (
        route: found.route.copyWith(id: id),
        known: found.known,
        problem: found.problem,
      );
    } finally {
      lookup.wanted.clear();
      // What is missing can be there the next time.
      if (!isComplete && identical(_lookups[key], lookup)) {
        _lookups.remove(key);
      }
    }
  }

  /// The last tours, so that a second look needs no second request.
  final _lookups = <Object, _Lookup>{};

  Future<TourDetails?> _lookUp(GivenTour tour, _Lookup lookup) async {
    final parts = <PlannedRoute>[];
    var known = 0.0;
    var asked = 0;
    String? problem;
    // One after the other: BRouter turns down several requests at once.
    for (final piece in tour.pieces(_pieceLength)) {
      if (problem != null || asked >= _mostPieces || piece.length < 100) {
        parts.add(plainRoute(piece));
        continue;
      }
      asked++;
      // The line is on the map already, so there is time for a second try.
      for (var i = 0; i < 2; i++) {
        if (!lookup.isWanted) return null;
        try {
          for (final (part, isKnown) in await _match(piece)) {
            parts.add(part);
            if (isKnown) known += part.distance;
          }
          problem = null;
          break;
        } on RoutingException catch (e) {
          problem = e.message;
          if (i == 0) await Future<void>.delayed(retryPause * 3);
        }
      }
      if (problem != null) parts.add(plainRoute(piece));
    }
    return (
      route: joinRoutes(
        levelHeights(parts),
        id: newId(),
        name: tour.name,
        destination: Place(tour.name, tour.points.last),
        facts: tour.facts,
      ),
      known: known,
      problem: problem,
    );
  }

  static const _pieceLength = 25000.0;

  /// Keeps the load on the free service low.
  static const _mostPieces = 8;

  /// Splits [piece] into stretches where BRouter goes the same way, and the
  /// others.
  Future<List<(PlannedRoute, bool)>> _match(GivenTour piece) async {
    final stops = _stops(piece.points, piece.loose ? 0 : 250);
    final places = [for (final i in stops) Place('', piece.points[i])];
    final route = parseRoute(
      await _get(
        brouterUrl.replace(
          queryParameters: {
            'lonlats': places.map(_lonLat).join('|'),
            ...switch (piece.sport) {
              Sport.cycling => {'profile': 'trekking'},
              // The tour is chosen already, so hard paths are no obstacle.
              Sport.hiking => {
                'profile': 'hiking-mountain',
                'profile:SAC_scale_limit': '6',
              },
            },
            'alternativeidx': '0',
            'format': 'geojson',
            'timode': '2',
          },
        ),
      ),
      start: Place(
        tr('Beginn der Tour', 'Start of the tour'),
        piece.points.first,
      ),
      destination: Place(piece.name, piece.points.last),
      preferPaths: true,
      sport: piece.sport,
    );
    if (piece.loose) return [(route, true)];

    final found = [
      0,
      for (final v in locateVias(
        route.points,
        places.sublist(1, places.length - 1),
      ))
        v.pointIndex,
      route.points.length - 1,
    ];
    final same = [
      for (var i = 0; i < stops.length - 1; i++)
        found[i] < found[i + 1] &&
            _sameWay(
              piece.points.sublist(stops[i], stops[i + 1] + 1),
              route.points.sublist(found[i], found[i + 1] + 1),
            ),
    ];
    final result = <(PlannedRoute, bool)>[];
    var from = 0;
    for (var i = 1; i <= same.length; i++) {
      if (i < same.length && same[i] == same[from]) continue;
      result.add(
        same[from]
            ? (sliceRoute(route, found[from], found[i]), true)
            : (plainRoute(piece.part(stops[from], stops[i])), false),
      );
      from = i;
    }
    return result;
  }

  /// Indexes of [points] about [step] metres apart, with both ends.
  static List<int> _stops(List<LatLng> points, double step) {
    final result = [0];
    var metres = 0.0;
    for (var i = 1; i < points.length - 1; i++) {
      metres += distanceBetween(points[i - 1], points[i]);
      if (metres < step) continue;
      result.add(i);
      metres = 0;
    }
    return result..add(points.length - 1);
  }

  static bool _sameWay(List<LatLng> a, List<LatLng> b) {
    final (lengthA, lengthB) = (lengthOf(a), lengthOf(b));
    return (lengthA - lengthB).abs() <= lengthA * 0.25 + 50 &&
        staysNear(a, b) &&
        staysNear(b, a);
  }

  static String _lonLat(Place p) =>
      '${p.position.longitude.toStringAsFixed(6)},'
      '${p.position.latitude.toStringAsFixed(6)}';

  /// Extra cost of a kilometre on each kind of ground, as a multiple of the
  /// same way on asphalt.
  static Map<String, String> _ground(BikeKind bike) {
    final (fine, rough, bad, cobbles) = switch (bike) {
      BikeKind.road => (2.0, 5.0, 8.0, 2.5),
      BikeKind.gravel => (0.0, 0.15, 1.5, 0.6),
      BikeKind.trekking || BikeKind.electric => (0.15, 0.8, 2.5, 0.8),
      BikeKind.mountain => (0.0, 0.0, 0.6, 0.3),
    };
    return {
      'profile:ground_fine': '$fine',
      'profile:ground_rough': '$rough',
      'profile:ground_bad': '$bad',
      'profile:ground_cobbles': '$cobbles',
    };
  }

  /// Hands the app's rules to BRouter ahead of time, so that the first route
  /// comes sooner.
  Future<void> prepare() => _ownProfile();

  Future<String?>? _handover;

  /// The app's rules at BRouter, handed over once. Null when that does not
  /// work.
  Future<String?> _ownProfile() async =>
      _profile ??
      await (_handover ??= _handOver().whenComplete(() => _handover = null));

  Future<String?> _handOver() async {
    try {
      final response = await _client
          .post(
            brouterProfileUrl,
            headers: _headers,
            body: utf8.encode(await loadProfile()),
          )
          .timeout(const Duration(seconds: 20));
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      if (json['error'] != null) return null;
      return _profile = json['profileid'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// The way out when BRouter does not take the app's rules: none of its own
  /// profiles is best everywhere, so two are asked and the better answer wins.
  Future<PlannedRoute> _withStandardProfiles(
    Future<PlannedRoute> Function(Map<String, String>) ask,
  ) async {
    RoutingException? problem;
    final routes = <PlannedRoute>[];
    Future<void> tryProfile(Map<String, String> profile) async {
      try {
        routes.add(await ask(profile));
      } on RoutingException catch (e) {
        problem = e;
      }
    }

    await Future.wait([
      tryProfile({'profile': 'trekking'}),
      tryProfile({'profile': 'trekking', 'profile:consider_traffic': '1'}),
    ]);
    // One of the two answers is enough.
    if (routes.isEmpty) throw problem!;
    return mostBikeFriendly(routes);
  }

  Future<String> _get(Uri url, {bool retry = true}) async {
    final http.Response response;
    try {
      response = await _client
          .get(url, headers: _headers)
          .timeout(networkTimeout);
    } on TimeoutException {
      throw RoutingException(
        tr('Der Dienst antwortet nicht.', 'The service does not answer.'),
      );
    } catch (_) {
      throw RoutingException(
        tr('Keine Internetverbindung.', 'No internet connection.'),
      );
    }
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode == 200) return body;
    // Measured on brouter.de: status 500 and an empty body.
    if (response.statusCode == 500 && url.query.contains('custom_')) {
      throw _UnknownProfile();
    }
    if (body.contains('not mapped')) {
      throw RoutingException(
        tr(
          'Ein Punkt der Route liegt nicht an einem Weg. '
              'Bitte etwas verschieben.',
          'A point of the route is not near any path. Please move it a little.',
        ),
      );
    }
    if (body.contains('no track found') || body.contains('island')) {
      throw RoutingException(
        tr(
          'Zwischen diesen Punkten gibt es keinen Weg.',
          'There is no way between these points.',
        ),
      );
    }
    // Measured on brouter.de: very long routes get this answer, and too many
    // requests in a short time.
    if (response.statusCode == 403) {
      throw RoutingException(
        tr(
          'Der Dienst lehnt die Route ab. Sie ist zu lang, oder es waren zu '
              'viele Anfragen. Warte kurz und versuche es noch einmal.',
          'The service refuses the route. It is too long, or there were '
              'too many requests. Wait a moment and try again.',
        ),
      );
    }
    // BRouter cancels requests with status 400 when it is busy. The same
    // request usually works right after that.
    if (retry && response.statusCode != 429) {
      await Future<void>.delayed(retryPause);
      return _get(url, retry: false);
    }
    throw RoutingException(
      tr(
        'Der Dienst ist gerade überlastet. Bitte später noch einmal versuchen.',
        'The service is overloaded right now. Please try again later.',
      ),
    );
  }
}

List<Place> parsePlaces(String body) {
  final json = jsonDecode(body) as Map<String, dynamic>;
  final places = <Place>[];
  for (final feature in json['features'] as List) {
    final p = feature['properties'] as Map<String, dynamic>;
    final c = feature['geometry']['coordinates'] as List;
    final street = [
      p['street'],
      p['housenumber'],
    ].whereType<String>().join(' ');
    final town = [
      p['postcode'],
      p['city'] ?? p['county'],
    ].whereType<String>().join(' ');
    final name = p['name'] as String? ?? street;
    if (name.isEmpty) continue;
    final detail = {
      if (street.isNotEmpty && street != name) street,
      if (town.isNotEmpty && town != name) town,
      if (p['country'] case final String country) country,
    };
    places.add(
      Place(
        name,
        LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
        detail: detail.join(', '),
      ),
    );
  }
  return places;
}

/// The route with much cycle path, little main road and no long detour. A main
/// road counts double, because it spoils a ride more than a quiet street does.
PlannedRoute mostBikeFriendly(List<PlannedRoute> routes) {
  final shortest = routes.map((r) => r.distance).reduce(min);
  double score(PlannedRoute r) =>
      r.pathShare -
      2 * r.busyShare -
      (shortest == 0 ? 0 : r.distance / shortest - 1);
  return routes.reduce((a, b) => score(b) > score(a) ? b : a);
}

/// BRouter's numbers for turn instructions.
const _turnKinds = {
  2: TurnKind.left,
  3: TurnKind.slightLeft,
  4: TurnKind.sharpLeft,
  5: TurnKind.right,
  6: TurnKind.slightRight,
  7: TurnKind.sharpRight,
  8: TurnKind.keepLeft,
  9: TurnKind.keepRight,
  10: TurnKind.uTurn,
  11: TurnKind.uTurn,
  13: TurnKind.roundabout,
  14: TurnKind.roundabout,
  15: TurnKind.uTurn,
  17: TurnKind.keepLeft,
  18: TurnKind.keepRight,
};

PlannedRoute parseRoute(
  String body, {
  required Place start,
  required Place destination,
  required bool preferPaths,
  List<Place> vias = const [],
  Sport sport = Sport.cycling,
  BikeKind? bike,
}) {
  final Map<String, dynamic> feature;
  try {
    feature =
        ((jsonDecode(body) as Map<String, dynamic>)['features'] as List).first
            as Map<String, dynamic>;
  } catch (_) {
    throw RoutingException(
      tr(
        'Der Routendienst hat keine Route geliefert.',
        'The routing service did not return a route.',
      ),
    );
  }
  final p = feature['properties'] as Map<String, dynamic>;
  final coordinates = feature['geometry']['coordinates'] as List;
  final points = [
    for (final c in coordinates)
      LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
  ];
  final heights = [
    for (final c in coordinates)
      (c as List).length < 3 ? null : (c[2] as num).toDouble(),
  ];
  if (points.length < 2) {
    throw RoutingException(
      tr(
        'Start und Ziel liegen zu nah beieinander.',
        'Start and destination are too close together.',
      ),
    );
  }
  double number(String key) => double.tryParse('${p[key]}') ?? 0;
  final up = number('filtered ascend');
  final messages = p['messages'] as List? ?? const [];
  return PlannedRoute(
    id: newId(),
    name: PlannedRoute.nameFor(start, vias, destination),
    sport: sport,
    created: DateTime.now(),
    start: start,
    destination: destination,
    points: points,
    heights: heights.nonNulls.isEmpty ? const [] : heights,
    turns: [
      for (final hint in p['voicehints'] as List? ?? const [])
        if (_turnKinds[hint[1]] case final kind?)
          if (hint[0] as int < points.length)
            Turn(hint[0] as int, kind, roundaboutExit: (hint[2] as int).abs()),
    ],
    distance: number('track-length'),
    // BRouter's walking times are optimistic, so the app uses its own.
    duration: sport == Sport.hiking
        ? hikingTime(
            distance: number('track-length'),
            up: up,
            down: up - number('plain-ascend'),
          )
        : Duration(seconds: number('total-time').round()),
    ascent: up,
    pathShare: _share(
      messages,
      sport == Sport.hiking ? isFootpath : isCycleway,
    ),
    busyShare: _share(
      messages,
      sport == Sport.hiking ? isRoadWithoutSidewalk : isBusyRoad,
    ),
    preferPaths: preferPaths,
    bike: bike,
    vias: locateVias(points, vias),
    sections: _sections(messages, points, sport),
    grade: sport == Sport.hiking ? _grade(messages) : 0,
  );
}

/// The hardest piece of the way on the SAC scale, 0 when nothing is known.
int _grade(List messages) {
  if (messages.isEmpty) return 0;
  final tags = (messages.first as List).indexOf('WayTags');
  if (tags < 0) return 0;
  return messages
      .skip(1)
      .map((row) => sacGrade('${(row as List)[tags]}'))
      .fold(0, max);
}

List<WaySection> _sections(List messages, List<LatLng> points, Sport sport) {
  if (messages.length < 2) return const [];
  final header = messages.first as List;
  final [lon, lat, distance, tags] = [
    for (final name in ['Longitude', 'Latitude', 'Distance', 'WayTags'])
      header.indexOf(name),
  ];
  if ([lon, lat, distance, tags].any((i) => i < 0)) return const [];
  int number(Object? value) => int.tryParse('$value') ?? 0;
  int millionths(double degrees) => (degrees * 1e6).round();
  return waySections(
    [for (final p in points) (millionths(p.longitude), millionths(p.latitude))],
    [
      for (final row in messages.skip(1))
        (
          number(row[lon]),
          number(row[lat]),
          number(row[distance]),
          '${row[tags]}',
        ),
    ],
    sport,
  );
}

/// Part of the distance on ways that match [test].
double _share(List messages, bool Function(String wayTags) test) {
  if (messages.length < 2) return 0;
  final header = messages.first as List;
  final distance = header.indexOf('Distance');
  final tags = header.indexOf('WayTags');
  if (distance < 0 || tags < 0) return 0;
  var total = 0;
  var matching = 0;
  for (final row in messages.skip(1)) {
    final metres = int.tryParse('${row[distance]}') ?? 0;
    total += metres;
    if (test('${row[tags]}')) matching += metres;
  }
  return total == 0 ? 0 : matching / total;
}
