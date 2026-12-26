import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:openfitbike/config.dart';
import 'package:openfitbike/controllers/navigation_controller.dart';
import 'package:openfitbike/data/tour_files.dart';
import 'package:openfitbike/logic/geo.dart';
import 'package:openfitbike/logic/given_tour.dart';
import 'package:openfitbike/logic/stitch.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services/routing.dart';
import 'package:openfitbike/services/tour_finder.dart';

import 'helpers.dart';
import 'routing_test.dart' show metres;

GivenTour tourOf(
  List<LatLng> points, {
  Sport sport = Sport.cycling,
  Set<int> gaps = const {},
}) => GivenTour(name: 'Runde', sport: sport, points: points, gaps: gaps);

/// A square with sides of 1 km, a point every 100 m, clockwise from its south
/// west corner.
final square = [
  for (var i = 0; i < 10; i++) metres(i * 100),
  for (var i = 0; i < 10; i++) metres(1000, i * 100),
  for (var i = 0; i < 10; i++) metres(1000 - i * 100, 1000),
  for (var i = 0; i <= 10; i++) metres(0, 1000 - i * 100),
];

/// Answers like BRouter with straight lines between the places it is asked
/// for, moved east by [aside] metres. With [line], along that.
http.Response alongPlaces(
  Uri url, {
  double aside = 0,
  String tags = 'highway=cycleway surface=asphalt',
  List<LatLng>? line,
}) {
  final places = [
    for (final p in url.queryParameters['lonlats']!.split('|'))
      [for (final c in p.split(',')) double.parse(c)],
  ];
  if (line != null) {
    final first = LatLng(places.first[1], places.first[0]);
    final onward =
        distanceBetween(first, line.first) < distanceBetween(first, line.last);
    places
      ..clear()
      ..addAll([
        for (final p in onward ? line : line.reversed)
          [p.longitude, p.latitude],
      ]);
  }
  final points = [
    for (final [lon, lat] in places)
      [lon + aside / (111195.08 * cos(lat * pi / 180)), lat],
  ];
  String millionths(double degrees) => '${(degrees * 1e6).round()}';
  final length = lengthOf([for (final [lon, lat] in points) LatLng(lat, lon)]);
  return http.Response(
    jsonEncode({
      'features': [
        {
          'properties': {
            'track-length': '${length.round()}',
            'filtered ascend': '20',
            'plain-ascend': '0',
            'total-time': '600',
            'voicehints': [
              [1, 5, 0, 100.0, 90],
            ],
            'messages': [
              ['Longitude', 'Latitude', 'Distance', 'WayTags'],
              [
                millionths(points.last[0]),
                millionths(points.last[1]),
                '${length.round()}',
                tags,
              ],
            ],
          },
          'geometry': {'coordinates': points},
        },
      ],
    }),
    200,
  );
}

RoutingService routing(
  http.Response Function(Uri url) answer, [
  List<Uri>? asked,
]) => RoutingService(
  retryPause: Duration.zero,
  loadProfile: () async => throw StateError('none'),
  client: MockClient((r) async {
    if (r.method == 'GET') asked?.add(r.url);
    return r.method == 'GET' ? answer(r.url) : http.Response('{}', 500);
  }),
);

void main() {
  test('finds a place along a line', () {
    final way = [metres(0), metres(100), metres(100), metres(300)];
    expect(distanceBetween(placeAlong(way, 0), metres(0)), lessThan(0.1));
    expect(distanceBetween(placeAlong(way, 40), metres(40)), lessThan(0.1));
    expect(distanceBetween(placeAlong(way, 250), metres(250)), lessThan(0.1));
    expect(placeAlong(way, 999), way.last);
  });

  // For the vibration before a turn.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stitching a signposted way', () {
    GivenTour? join(
      List<List<LatLng>> ways, {
      List<List<LatLng>> oneWay = const [],
    }) => stitch(
      [
        for (final w in ways) (points: w, oneWay: false),
        for (final w in oneWay) (points: w, oneWay: true),
      ],
      name: 'Weg',
      sport: Sport.hiking,
    );

    test('turns its parts around', () {
      final (a, b, c, d) = (metres(0), metres(500), metres(900), metres(1500));
      expect(
        join([
          [b, a],
          [b, c],
          [d, c],
        ])!.points,
        [a, b, c, d],
      );
      expect(
        join([
          [a, b],
          [c, b],
          [c, d],
        ])!.points,
        [a, b, c, d],
      );
    });

    test('finds touching parts in any order', () {
      final (a, b, c, d) = (metres(0), metres(500), metres(900), metres(1500));
      final tour = join([
        [a, b],
        [c, d],
        [b, c],
      ])!;
      expect(tour.points, [a, b, c, d]);
      expect(tour.gaps, isEmpty);
      expect(tour.missing, 0);
    });

    test('bridges short holes and reports what is left out', () {
      final tour = join([
        [metres(0), metres(2000)],
        [metres(2300), metres(4000)],
        [metres(9000), metres(9800)],
      ])!;
      expect(tour.points.length, 4);
      expect(tour.gaps, {1});
      expect(tour.missing, closeTo(800, 1));
      expect(tour.reversed.gaps, {1});
      expect(tour.reversed.points.first, metres(4000));
    });

    test('keeps each direction on its own side of the street', () {
      final (a, b, c, d) = (metres(0), metres(500), metres(900), metres(1500));
      final (there, back) = (metres(700, 80), metres(700, -80));
      final tour = join(
        [
          [c, d],
          [a, b],
        ],
        oneWay: [
          [c, back, b],
          [b, there, c],
        ],
      )!;
      final (onward, reversed) = tour.points.first == a
          ? (tour, tour.reversed)
          : (tour.reversed, tour);
      expect(onward.points, [a, b, there, c, d]);
      expect(reversed.points, [d, c, back, b, a]);
      expect(tour.reversed.reversed.points, tour.points);
      expect(
        tour.withSport(Sport.cycling).reversed.points,
        tour.reversed.points,
      );
      expect(tour.missing, 0);
    });

    test('closes a loop with a one-way street', () {
      final (a, b, c, d) = (
        metres(0),
        metres(1000),
        metres(1000, 1000),
        metres(0, 1000),
      );
      final tour = join(
        [
          [c, d],
          [a, b],
          [d, a],
        ],
        oneWay: [
          [b, metres(1010, 500), c],
          [c, metres(990, 500), b],
        ],
      )!;
      expect(tour.isLoop, isTrue);
      expect(tour.length, closeTo(4000, 20));
      expect(tour.points.first, tour.points.last);
      expect(tour.missing, 0, reason: 'the other side of the same street');
    });

    test('reads the roles of its parts', () {
      Map<String, Object?> member(String role, [String type = 'way']) => {
        'type': type,
        'role': role,
        'geometry': [
          {'lat': 52, 'lon': 13},
          null,
          {'lat': 53, 'lon': 13},
        ],
      };
      final parts = parseParts([
        member(''),
        member('forward'),
        member('backward'),
        member('alternative'),
        member('', 'node'),
      ]);
      expect([for (final p in parts) p.oneWay], [false, true, true]);
      expect([for (final p in parts) p.points.first.latitude], [52, 52, 53]);
    });

    test('knows a net from a way', () {
      expect(
        join([
          for (var i = 0; i < 6; i++)
            [metres(i * 3000), metres(i * 3000 + 900)],
        ]),
        isNull,
      );
      expect(join(const []), isNull);
    });

    test('works with a real one', () {
      final json = jsonDecode(
        File('test/fixtures/overpass_way.json').readAsStringSync(),
      ) as Map;
      final lines = [
        for (final p in parseParts(json['elements'][0]['members'] as List))
          p.points,
      ];
      final tour = join(lines)!;
      final total = lines.fold(0.0, (sum, l) => sum + lengthOf(l));
      expect(lines.length, 17);
      expect(tour.length, closeTo(total, 1));
      expect(tour.gaps, isEmpty);
      expect(tour.missing, 0);
      for (var i = 1; i < tour.points.length; i++) {
        expect(tour.points[i], isNot(tour.points[i - 1]));
      }
    });
  });

  group('A given tour', () {
    test('stays complete when a loop begins elsewhere', () {
      final tour = tourOf(square);
      expect(tour.isLoop, isTrue);
      final entered = tour.enteredAt(metres(450, -30));
      expect(entered.length, closeTo(tour.length, 1));
      expect(distanceBetween(entered.points.first, metres(450)), lessThan(1));
      expect(entered.points.last, entered.points.first);
      expect(entered.isLoop, isTrue);
      // Still clockwise.
      expect(entered.points[1], metres(500));
      expect(entered.reversed.points[1], entered.points.reversed.toList()[1]);
    });

    test('keeps the holes of a loop in place', () {
      for (final hole in [2, 20]) {
        final tour = tourOf(square, gaps: {hole});
        final (from, to) = (square[hole], square[hole + 1]);
        final entered = tour.enteredAt(metres(1000, 450));
        final at = entered.gaps.single;
        expect(entered.points[at], from);
        expect(entered.points[at + 1], to);
      }
    });

    test('loses the part before when it is no loop', () {
      final tour = tourOf([metres(0), metres(1000), metres(3000)]);
      expect(tour.isLoop, isFalse);
      final entered = tour.enteredAt(metres(1600, 80));
      expect(entered.length, closeTo(1400, 2));
      expect(entered.points.last, metres(3000));
      // Not at its end, or nothing would be left.
      expect(tour.enteredAt(metres(2950)).length, tour.length);
    });

    test('is split at holes and after a while', () {
      final tour = tourOf(
        [
          for (var i = 0; i <= 10; i++) metres(i * 1000),
          for (var i = 0; i <= 2; i++) metres(10400 + i * 1000),
        ],
        gaps: {10},
      );
      final pieces = tour.pieces(6000);
      expect([for (final p in pieces) p.length.round()], [6000, 4000, 2000]);
      expect(pieces[1].points.first, pieces[0].points.last);
    });

    test('has turns where its line bends', () {
      final turns = turnsAlong(square);
      expect([for (final t in turns) t.pointIndex], [10, 20, 30]);
      expect({for (final t in turns) t.kind}, {TurnKind.right});
      // A wide bend is no turn, and there and back is one.
      final bow = [
        for (var i = 0; i <= 60; i++)
          metres(500 * sin(i * pi / 60), 500 - 500 * cos(i * pi / 60)),
      ];
      expect(turnsAlong(bow), isEmpty);
      expect(
        turnsAlong([metres(0), metres(500), metres(1)]).single.kind,
        TurnKind.uTurn,
      );
    });

    test('counts climbs without small ups and downs', () {
      final climb = climbOf([100, 102, 101, 150, 149, 151, 120])!;
      expect(climb.up, inInclusiveRange(48, 52));
      expect(climb.down, inInclusiveRange(29, 31));
      expect(climbOf([100, null, 200]), isNull);
      expect(climbOf(const []), isNull);
    });
  });

  group('A GPX file', () {
    GivenTour read(String gpx, {String name = ''}) => TourFiles.readRoute(
      Uint8List.fromList(utf8.encode(gpx)),
      fileName: name,
    );
    String points(String tag, List<LatLng> places) => [
      for (final p in places)
        '<$tag lat="${p.latitude}" lon="${p.longitude}"><ele>120</ele></$tag>',
    ].join();

    test('needs no times', () {
      final tour = read(
        '<?xml version="1.0"?><gpx><trk><name>Seenrunde</name>'
        '<type>hiking</type><trkseg>${points('trkpt', square.take(15).toList())}'
        '</trkseg><trkseg>${points('trkpt', square.skip(14).toList())}'
        '</trkseg></trk></gpx>',
      );
      expect(tour.name, 'Seenrunde');
      expect(tour.sport, Sport.hiking);
      expect(tour.length, closeTo(4000, 2));
      expect(tour.isLoop, isTrue);
      expect(tour.points.length, 5, reason: 'only the corners matter');
      expect(tour.elevations, List.filled(5, 120));
      expect(tour.loose, isFalse);
    });

    test('can hold only places on the way', () {
      final tour = read(
        '<gpx><metadata><name>Zum See</name></metadata><rte>'
        '${points('rtept', [metres(0), metres(2000, 900), metres(5000)])}'
        '</rte></gpx>',
      );
      expect(tour.name, 'Zum See');
      expect(tour.points.length, 3);
      expect(tour.loose, isTrue);
      expect(tour.sport, Sport.cycling);
    });

    test('takes its name from the file and explains errors', () {
      final track = '<trk><trkseg>${points('trkpt', square)}</trkseg></trk>';
      expect(read('<gpx>$track</gpx>', name: 'Elbe.GPX').name, 'Elbe');
      for (final bad in ['<gpx></gpx>', '{"a":1}', '<gpx><trk>', '<html/>']) {
        expect(() => read(bad), throwsFormatException, reason: bad);
      }
    });
  });

  group('Signposted ways nearby', () {
    final list = File('test/fixtures/overpass_list.json').readAsStringSync();
    http.Response answer(String body) =>
        http.Response.bytes(utf8.encode(body), 200);
    TourFinder finder(http.Response Function(http.Request r) reply) =>
        TourFinder(
          retryPause: Duration.zero,
          client: MockClient((r) async => reply(r)),
        );

    test('are read from a real answer, short ones first', () async {
      late http.Request request;
      final ways = await finder((r) {
        request = r;
        return answer(list);
      }).near(const LatLng(47.49237, 11.10456), Sport.hiking, radius: 5000);
      final query = request.bodyFields['data']!;
      expect(query, contains('(around:5000,47.49,11.10)'));
      expect(query, contains('hiking|foot'));
      expect(request.headers['User-Agent'], userAgent);
      expect(ways.length, 16, reason: 'without two nets');
      for (var i = 1; i < ways.length; i++) {
        expect(ways[i].length, greaterThanOrEqualTo(ways[i - 1].length));
      }
      final names = [for (final w in ways) w.name];
      expect(names, contains('Philosophenweg'));
      expect(names, contains('Weg KE2'), reason: 'only a number');
      expect(ways.last.name, contains('Via Romea'));
      expect(ways.last.isLongDistance, isTrue);
      expect(ways.where((w) => w.isLoop).length, 1);
    });

    test('are asked for again when the server is busy', () async {
      final hosts = <String>[];
      final busy = finder((r) {
        hosts.add(r.url.host);
        return switch (hosts.length) {
          1 => http.Response('<html>busy</html>', 504),
          2 => answer('{"remark":"runtime error: timed out","elements":[]}'),
          3 => http.Response('at capacity', 502),
          _ => answer(list),
        };
      });
      final ways = await busy.near(metres(0), Sport.hiking, radius: 5000);
      expect(ways, isNotEmpty);
      expect(
        await busy.near(metres(0), Sport.hiking, radius: 5000),
        hasLength(ways.length),
      );
      expect(hosts, [
        overpassUrls[0].host,
        overpassUrls[0].host,
        overpassUrls[1].host,
        overpassUrls[0].host,
      ]);
    });

    testWidgets('come with the first answer when a server lets requests wait', (
      tester,
    ) async {
      for (final late in [0, 1]) {
        final waiting = [
          for (var i = 0; i < 6; i++) Completer<http.Response>(),
        ];
        var asked = 0;
        List<SignedWay>? ways;
        unawaited(
          TourFinder(client: MockClient((_) => waiting[asked++].future))
              .near(metres(0), Sport.hiking, radius: 1)
              .then((w) => ways = w),
        );
        await tester.pump(const Duration(seconds: 7));
        expect(asked, 1);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect((asked, ways), (2, null), reason: 'the first one still waits');
        waiting[late].complete(answer(list));
        await tester.pump();
        await tester.pump();
        expect(ways, isNotEmpty);
        for (final w in waiting.where((w) => !w.isCompleted)) {
          w.complete(http.Response('', 504));
        }
        await tester.pump(const Duration(seconds: 65));
      }
    });

    test('explain what is wrong', () async {
      Future<void> says(http.Response Function() reply, String text) =>
          expectLater(
            finder((_) => reply()).near(metres(0), Sport.cycling, radius: 1),
            throwsA(
              isA<RoutingException>().having(
                (e) => e.message,
                'message',
                contains(text),
              ),
            ),
          );
      await says(() => http.Response('', 429), 'überlastet');
      await says(() => http.Response('<html>', 200), 'überlastet');
      await says(() => throw http.ClientException('x'), 'Internet');
    });

    test('load their line', () async {
      const way = SignedWay(
        id: 3161492,
        facts: WayFacts(id: 1),
        name: 'Kramerplateauweg',
        sport: Sport.hiking,
        length: 6600,
      );
      final body = File('test/fixtures/overpass_way.json').readAsStringSync();
      final tour = await finder((r) {
        expect(r.bodyFields['data'], contains('relation(3161492);out geom;'));
        return answer(body);
      }).load(way);
      expect(tour.name, way.name);
      expect(tour.length, closeTo(6600, 100));
      await expectLater(
        finder((_) => answer('{"elements":[]}')).load(way),
        throwsA(isA<RoutingException>()),
      );
    });
  });

  group('Details of a given tour', () {
    final line = [for (var i = 0; i <= 30; i++) metres(i * 100)];

    test('come from BRouter when it finds the same way', () async {
      final asked = <Uri>[];
      final (:route, :known, :problem) = (await routing(
        alongPlaces,
        asked,
      ).follow(tourOf(line), id: 'x'))!;
      expect(asked.single.queryParameters['profile'], 'trekking');
      expect(
        asked.single.queryParameters['lonlats']!.split('|').length,
        11,
        reason: 'a place every 250 m or a little more',
      );
      expect(problem, isNull);
      expect(known, closeTo(3000, 2));
      expect(route.id, 'x');
      expect(route.given, isTrue);
      expect(route.tourName, 'Runde');
      expect(route.ascent, 20);
      expect(route.turns.single.kind, TurnKind.right);
      expect(route.sections.single.way, WayKind.own);
      final copy = PlannedRoute.fromJson(route.toJson());
      expect(copy.given, isTrue);
      expect(copy.tourName, 'Runde');
    });

    test('are left out where BRouter goes another way', () async {
      final asked = <Uri>[];
      final (:route, :known, :problem) = (await routing(
        (url) => alongPlaces(url, aside: 80),
        asked,
      ).follow(tourOf(line), id: 'x'))!;
      expect(asked.length, 1);
      expect(known, 0);
      expect(problem, isNull);
      expect(route.points, line);
      expect(route.sections, isEmpty);
    });

    test('cover the rest when BRouter differs in one place', () async {
      final detour = [...line]..insert(16, metres(1550, 200));
      final (:route, :known, :problem) = (await routing(
        (url) => alongPlaces(url, line: detour),
      ).follow(tourOf(line), id: 'x'))!;
      expect(problem, isNull);
      expect(known, closeTo(2700, 2), reason: '1500 to 1800 m is not the way');
      expect(route.points, line);
      expect(route.distance, closeTo(3000, 2));
      expect(
        [for (final s in route.sections) (s.from, s.to)],
        [(0, 15), (18, 30)],
      );
      expect(route.pathShare, 1);
    });

    test('do not matter when BRouter is busy', () async {
      final (:route, :known, :problem) = (await routing(
        (_) => http.Response('busy', 400),
      ).follow(tourOf(square), id: 'x'))!;
      expect(problem, contains('überlastet'));
      expect(known, 0);
      expect(route.points, square);
      expect(route.turns.length, 3);
    });

    test('are looked up between holes', () async {
      final asked = <Uri>[];
      final (:route, :known, problem: _) = (await routing(alongPlaces, asked)
          .follow(
            tourOf(
              [metres(0), metres(1500), metres(1900, 100), metres(1900, 1600)],
              gaps: {1},
            ),
            id: 'x',
          ))!;
      expect(asked.length, 2);
      expect(known, closeTo(3000, 2));
      expect(route.points.length, 4);
      expect(route.sections.length, 2);
      expect(route.sections.last.from, 2);
      expect(
        route.turns.any((t) => t.pointIndex == 2),
        isTrue,
        reason: 'the bend where the parts meet',
      );
    });

    test('are looked up once for two pages', () async {
      final asked = <Uri>[];
      final service = routing(alongPlaces, asked);
      final both = await Future.wait([
        service.follow(tourOf(line), id: 'a'),
        service.follow(tourOf([...line]), id: 'b'),
      ]);
      expect(asked.length, 1);
      expect([for (final d in both) d!.route.id], ['a', 'b']);
      expect(both.last!.route.sections, both.first!.route.sections);
      await service.follow(tourOf(line), id: 'c');
      expect(asked.length, 1);
      // The other direction and another sport are something else.
      await service.follow(tourOf(line).reversed, id: 'd');
      await service.follow(tourOf(line, sport: Sport.hiking), id: 'e');
      expect(asked.length, 3);
    });

    test('are asked for again after a failure', () async {
      final asked = <Uri>[];
      var busy = true;
      final service = routing(
        (url) => busy ? http.Response('busy', 400) : alongPlaces(url),
        asked,
      );
      final first = await service.follow(tourOf(line), id: 'x');
      expect(first!.problem, isNotNull);
      busy = false;
      final second = await service.follow(tourOf(line), id: 'x');
      expect(second!.problem, isNull);
      expect(second.known, closeTo(3000, 2));
    });

    test('stop once every page is closed', () async {
      // Three requests long.
      final long = [for (var i = 0; i <= 600; i++) metres(i * 100)];
      final asked = <Uri>[];
      var isOpen = true;
      final service = routing((url) {
        isOpen = false;
        return alongPlaces(url);
      }, asked);
      expect(
        await service.follow(tourOf(long), id: 'x', wanted: () => isOpen),
        isNull,
      );
      expect(asked.length, 1);
      // Another page still needs it.
      isOpen = true;
      final both = await Future.wait([
        service.follow(tourOf(long), id: 'x', wanted: () => isOpen),
        service.follow(tourOf(long), id: 'y'),
      ]);
      expect(asked.length, 4);
      expect(both.last!.known, closeTo(60000, 50));
    });

    test('tell how hard a hike is', () async {
      final asked = <Uri>[];
      final (:route, known: _, problem: _) = (await routing(
        (url) => alongPlaces(url, tags: 'highway=path sac_scale=alpine_hiking'),
        asked,
      ).follow(tourOf(line, sport: Sport.hiking), id: 'x'))!;
      expect(asked.single.queryParameters['profile:SAC_scale_limit'], '6');
      expect(route.grade, 4);
      expect(PlannedRoute.fromJson(route.toJson()).grade, 4);
    });
  });

  group('Navigation along a given tour', () {
    late FakeLocation location;
    late List<List<LatLng>> asked;
    late NavigationController navigation;
    setUp(() {
      location = FakeLocation();
      asked = [];
      navigation = NavigationController(
        location,
        routing((url) {
          asked.add([
            for (final p in url.queryParameters['lonlats']!.split('|'))
              LatLng(
                double.parse(p.split(',')[1]),
                double.parse(p.split(',')[0]),
              ),
          ]);
          return alongPlaces(url);
        }),
      );
    });
    tearDown(() => navigation.stop());

    Future<void> ride(double north, double east, [int times = 1]) async {
      final p = metres(north, east);
      for (var i = 0; i < times; i++) {
        location.controller.add(
          TrackPoint(time: at(i), lat: p.latitude, lon: p.longitude),
        );
        await pumpEventQueue();
      }
    }

    test('leads to its beginning first', () async {
      await navigation.start(plainRoute(tourOf(square)));
      // 30 m beside the last side of the loop, which is not its end.
      await ride(-30, 500, 3);
      expect(navigation.arrived, isFalse);
      expect(distanceBetween(asked.first.last, square.first), lessThan(1));
      final route = navigation.route!;
      expect(route.given, isTrue);
      expect(route.vias.single.place.name, 'Beginn der Tour');
      expect(route.points.length, square.length + 1);
      await ride(0, 5);
      expect(navigation.reached!.name, 'Beginn der Tour');
      expect(navigation.arrived, isFalse);
      expect(navigation.progress!.remaining, closeTo(4000, 40));
    });

    test('can begin a loop at the nearest place', () async {
      await navigation.start(plainRoute(tourOf(square)));
      await ride(1100, 500, 3);
      asked.clear();
      expect(await navigation.skipVia(), isNull);
      expect(distanceBetween(asked.first.last, metres(1000, 500)), lessThan(1));
      final route = navigation.route!;
      expect(
        route.distance,
        closeTo(4100, 5),
        reason: '100 m to the loop, then all of it',
      );
      expect(
        distanceBetween(route.points.last, metres(1000, 500)),
        lessThan(1),
      );
    });

    test('keeps to the line after leaving it', () async {
      final tour = plainRoute(
        tourOf([for (var i = 0; i <= 50; i++) metres(i * 100)]),
      );
      await navigation.start(tour);
      await ride(0, 0);
      await ride(300, 0);
      expect(asked, isEmpty);
      await ride(820, 200, 3);
      expect(distanceBetween(asked.first.last, metres(800)), lessThan(1));
      final route = navigation.route!;
      expect(route.vias.single.place.name, 'Weiter auf der Tour');
      expect(route.points.last, tour.points.last);
      expect(route.points.sublist(2), tour.points.sublist(9));
      expect(route.tourName, 'Runde');
    });
  });
}
