import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/app.dart';
import 'package:openfitbike/controllers/user_settings.dart';
import 'package:openfitbike/data/memory_store.dart';
import 'package:openfitbike/data/tour_files.dart';
import 'package:openfitbike/logic/given_tour.dart';
import 'package:openfitbike/logic/route_profile.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services.dart';
import 'package:openfitbike/services/health_source.dart';
import 'package:openfitbike/services/heart_rate_sensor.dart';
import 'package:openfitbike/services/routing.dart';
import 'package:openfitbike/ui/chart.dart';
import 'package:openfitbike/ui/classic_map.dart';
import 'package:openfitbike/ui/focus_screen.dart';
import 'package:openfitbike/ui/running_bar.dart';
import 'package:openfitbike/ui/tour_insights.dart';
import 'package:openfitbike/ui/tour_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';
import 'routing_test.dart' show metres;

/// 2 km north: flat, then 100 m up, then down again.
PlannedRoute hill({List<double?>? heights}) => plainRoute(
  GivenTour(
    name: 'Hügel',
    sport: Sport.cycling,
    points: [for (var i = 0; i <= 20; i++) metres(i * 100)],
    elevations:
        heights ??
        [
          for (var i = 0; i <= 20; i++)
            i <= 5
                ? 100
                : i <= 15
                ? 100 + (i - 5) * 10
                : 200 - (i - 15) * 10,
        ],
  ),
);

void main() {
  group('the profile of a route', () {
    test('knows the climb that is left', () {
      final profile = RouteProfile.of(hill())!;
      expect(profile.points.first.x, 0);
      expect(profile.points.last.x, closeTo(2000, 2));
      expect(valueAt(profile.points, 1050), closeTo(155, 1));
      expect(profile.climbAfter(0), closeTo(100, 1));
      expect(profile.climbAfter(1000), closeTo(50, 1));
      expect(profile.climbAfter(1600), closeTo(0, 1));
      expect(profile.climbAfter(9999), 0);
      expect(profile.highest, 200);
      expect(profile.descent, closeTo(50, 1));
    });

    test('is left out when too little is known', () {
      expect(RouteProfile.of(hill(heights: List.filled(21, null))), isNull);
      expect(
        RouteProfile.of(
          hill(heights: [100, 101, ...List<double?>.filled(19, null)]),
        ),
        isNull,
      );
      // Single holes are bridged.
      expect(
        RouteProfile.of(
          hill(heights: [for (var i = 0; i <= 20; i++) i % 7 == 3 ? null : 50]),
        ),
        isNotNull,
      );
    });

    test('stays with the route in every form', () {
      final route = hill();
      final saved = PlannedRoute.fromJson(
        jsonDecode(jsonEncode(route.toJson())) as Map<String, dynamic>,
      );
      expect(saved.heights, route.heights);
      expect(GivenTour.of(saved).elevations, route.heights);
      final parts = [sliceRoute(route, 0, 8), sliceRoute(route, 8, 20)];
      expect(parts.first.heights.length, 9);
      final joined = joinRoutes(
        parts,
        id: 'r',
        name: 'r',
        destination: route.destination,
      );
      expect(joined.heights, route.heights);
      expect(joined.heights.length, joined.points.length);
      // Routes of version 1.8 have none.
      final old = route.toJson()..remove('heights');
      expect(
        PlannedRoute.fromJson(
          jsonDecode(jsonEncode(old)) as Map<String, dynamic>,
        ).heights,
        isEmpty,
      );
      final answer = parseRoute(
        File('test/fixtures/brouter_route.json').readAsStringSync(),
        start: Place('a', metres(0)),
        destination: Place('b', metres(1)),
        preferPaths: true,
      );
      expect(answer.heights.length, answer.points.length);
      expect(answer.heights.nonNulls, isNotEmpty);
    });
  });

  test('heights from two sources meet without a step', () {
    PlannedRoute part(List<double?> heights, {bool bare = false}) {
      final route = plainRoute(
        GivenTour(
          name: 'x',
          sport: Sport.cycling,
          points: [for (var i = 0; i < heights.length; i++) metres(i * 100)],
          elevations: heights,
        ),
      );
      if (bare) return route;
      final json = route.toJson()
        ..['sections'] = [
          [0, 1, 'own', 'smooth', 100],
        ];
      return PlannedRoute.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
    }

    final mapped = part([30, 32]);
    List<List<double?>> level(List<PlannedRoute> parts) => [
      for (final p in levelHeights(parts)) p.heights,
    ];
    expect(
      level([
        mapped,
        part([80, 90, 84], bare: true),
        mapped,
      ]),
      [
        [30, 32],
        [32, 39, 30],
        [30, 32],
      ],
    );
    expect(
      level([
        part([80, null, 84], bare: true),
        mapped,
      ]).first,
      [26, null, 30],
    );
    // Nothing to compare with.
    expect(
      level([
        part([80, 84], bare: true),
      ]).single,
      [80, 84],
    );
  });

  group('the evaluation', () {
    Tour tour(
      int day, {
      double km = 20,
      double ascent = 100,
      int minutes = 60,
      Sport sport = Sport.cycling,
      Map<int, int>? heart,
    }) => Tour(
      id: '$day',
      name: '$day',
      sport: sport,
      start: DateTime(2026, 5, day),
      end: DateTime(2026, 5, day, 2),
      distance: km * 1000,
      moving: Duration(minutes: minutes),
      ascent: ascent,
      heartSeconds: heart,
    );
    List<String> texts(Tour t, List<Tour> all, [int? maximum]) => [
      for (final (_, text) in insightsOf(t, all, maxHeartRate: maximum)) text,
    ];

    test('compares with earlier tours of the same sport', () {
      final before = [
        for (var d = 1; d <= 4; d++) tour(d),
        // Longer, but a hike, and later.
        tour(5, km: 90, sport: Sport.hiking),
      ];
      final best = tour(10, km: 25, ascent: 300);
      expect(texts(best, [...before, best]), [
        'Bisher deine längste Radtour',
        'Bisher deine Radtour mit dem meisten Anstieg',
        'Im Schnitt 5,0 km/h schneller als auf den 4 Radtouren davor',
      ]);
      expect(texts(tour(10, km: 15), before), [
        'Im Schnitt 5,0 km/h langsamer als auf den 4 Radtouren davor',
      ]);
      expect(texts(tour(10), before), isEmpty);
      // Broken since then.
      expect(texts(best, [...before, tour(20, km: 90)]).take(2), [
        'Damals deine längste Radtour',
        'Bisher deine Radtour mit dem meisten Anstieg',
      ]);
    });

    test('says nothing about records with few tours', () {
      expect(texts(tour(10, km: 90), [tour(1), tour(2)]), isEmpty);
    });

    test('names the zone with the most time', () {
      final t = tour(1, heart: {125: 600, 150: 200});
      expect(texts(t, const [], 190), [
        '75 % der Zeit in Zone 2 Leicht: gut für die Grundlagenausdauer',
      ]);
      expect(texts(t, const []), isEmpty);
      expect(texts(tour(1, heart: {125: 60}), const [], 190), isEmpty);
    });
  });

  group('doing a tour again', () {
    TourData ridden({List<Pause> pauses = const []}) => TourData(
      Tour(
        id: 'x',
        name: 'Seerunde',
        sport: Sport.hiking,
        start: at(0),
        end: at(400),
        pauses: pauses,
      ),
      [
        for (var s = 0; s <= 100; s++) north(s, s * 3.0, elevation: 50),
        north(150, 9000, accuracy: 300),
        for (var s = 300; s <= 400; s++) north(s, 900 + (s - 300) * 3.0),
      ],
      const [],
    );

    test('follows the way, with a gap where a pause led elsewhere', () {
      final way = GivenTour.repeat(ridden(pauses: [Pause(at(101), at(299))]))!;
      expect(way.name, 'Seerunde');
      expect(way.sport, Sport.hiking);
      expect(way.points.length, 4);
      expect(way.gaps, {1});
      expect(way.elevations.first, 50);
      expect(way.elevations.last, isNull);
      // A position from the mobile network is no part of the way.
      expect(way.length, closeTo(1200, 5));
      expect(GivenTour.repeat(ridden())!.gaps, isEmpty);
    });

    test('needs a way', () {
      final tour = ridden().tour;
      expect(GivenTour.repeat(TourData(tour, const [], const [])), isNull);
      expect(
        GivenTour.repeat(TourData(tour, [north(0, 0), north(9, 50)], const [])),
        isNull,
      );
    });
  });

  group('on the screen', () {
    late FakeLocation location;
    late FakeHealth health;
    late AppServices services;

    Future<void> show(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final cache = Directory.systemTemp.createTempSync('openfitbike');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => cache.path,
      );
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      services = AppServices(
        store: MemoryStore(),
        health: health,
        sensor: FakeSensor(),
        location: location,
        routing: RoutingService(
          client: MockClient((_) async => http.Response('{}', 200)),
          retryPause: Duration.zero,
        ),
      );
      services.settings.map = MapKind.classic;
      await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    setUp(() {
      location = FakeLocation();
      health = FakeHealth();
    });

    testWidgets('the marker moves along the planned heights', (tester) async {
      await show(tester);
      await services.navigation.start(hill());
      await services.recorder.start(name: 'Hügel');
      await tester.pump();
      final context = tester.element(find.byType(Scaffold).first);
      openFocus(context).ignore();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      LineChart chart() => tester.widget(find.byType(LineChart));
      expect(chart().marker, 0);
      expect(find.text('Höhe 100 m  ·  noch 100 m bergauf'), findsOneWidget);

      final start = services.recorder.tour!.start;
      for (var i = 1; i <= 50; i++) {
        location.controller.add(
          north(
            0,
            i * 20.0,
            elevation: 90,
            speed: 6,
          ).copyAt(start.add(Duration(seconds: 3 * i))),
        );
        await tester.pump();
      }
      await tester.pump();
      expect(chart().marker, closeTo(1000, 5));
      expect(find.text('Höhe 150 m  ·  noch 50 m bergauf'), findsOneWidget);
      expect(find.text('Noch'), findsOneWidget);
      expect(find.text('Ankunft'), findsOneWidget);

      // Without the route the heights so far take over.
      await tester.tap(find.byTooltip('Navigation beenden'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(FilledButton, 'Beenden').last);
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(services.navigation.active, isFalse);
      expect(services.recorder.active, isTrue);
      expect(find.text('Höhe 90 m'), findsOneWidget);
      expect(find.text('Hügel'), findsOneWidget);
      expect(tester.takeException(), isNull);

      services.live.pause();
      services.recorder.discard().ignore();
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a place is announced once, and the bar keeps the time', (
      tester,
    ) async {
      await show(tester);
      final route = hill();
      await services.navigation.start(
        joinRoutes(
          [route],
          id: 'r',
          name: 'Hügel',
          destination: route.destination,
          vias: [Via(Place('Quelle', metres(100)), 1)],
        ),
      );
      // Another sport than that of the route is a tour of its own.
      await services.startTour(Sport.hiking);
      expect(services.recorder.tour!.sport, Sport.hiking);
      expect(services.recorder.tour!.name, 'Wanderung');
      Future<void> open() async {
        openFocus(tester.element(find.byType(Scaffold).first)).ignore();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      await open();
      for (var i = 0; i <= 6; i++) {
        location.controller.add(
          north(0, i * 20.0).copyAt(DateTime.now().add(Duration(seconds: i))),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Zwischenziel erreicht: Quelle'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      // The message goes away by itself.
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Zwischenziel erreicht: Quelle'), findsNothing);
      expect(find.byType(RunningBar), findsOneWidget);
      await open();
      location.controller.add(
        north(0, 140).copyAt(DateTime.now().add(const Duration(seconds: 8))),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Zwischenziel erreicht: Quelle'), findsNothing);
      services.live.pause();
      services.recorder.discard().ignore();
      services.navigation.stop().ignore();
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a favourite with a note leads back to planning', (
      tester,
    ) async {
      await show(tester);
      for (final (id, name) in [('a', 'Alltag'), ('b', 'Seerunde')]) {
        final track = [
          for (var s = 0; s <= 100; s++) north(s, s * 5.0, elevation: 50),
        ];
        final tour = Tour(
          id: id,
          name: name,
          sport: Sport.cycling,
          start: at(0),
          end: at(100),
        );
        await services.library.importFile(
          TourFiles.encode([
            TourData(tour, id == 'a' ? track.sublist(1) : track, const []),
          ], ExportFormat.gpx),
          '$id.gpx',
        );
      }
      await tester.tap(find.text('Touren'));
      await tester.pumpAndSettle();
      expect(find.byType(FilterChip), findsNothing);
      await tester.tap(find.text('Seerunde'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Als Favorit merken'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Notiz hinzufügen'));
      await tester.tap(find.text('Notiz hinzufügen'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Schöne Badestelle');
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.text('Schöne Badestelle'), findsOneWidget);
      await goBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('Alltag'), findsOneWidget);
      await tester.tap(find.text('Favoriten (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Alltag'), findsNothing);
      expect(find.text('Schöne Badestelle'), findsOneWidget);

      await tester.tap(find.text('Seerunde'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Noch einmal fahren'));
      await tester.tap(find.text('Noch einmal fahren'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(pumpEventQueue);
      }
      expect(find.byType(TourScreen), findsNothing);
      expect(find.text('Navigation starten').hitTestable(), findsOneWidget);
      expect(find.text('Seerunde'), findsWidgets);
      expect(tester.takeException(), isNull);
      services.live.pause();
    });

    testWidgets('a tap on the map chooses a place', (tester) async {
      await show(tester);
      await tester.tap(find.text('Planen'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Zwischenziel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Auf der Karte wählen'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Zwischenziel: tippe auf die Karte'), findsOneWidget);
      await tester.tap(find.byType(ClassicMap).hitTestable());
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(pumpEventQueue);
      }
      expect(find.text('Zwischenziel: tippe auf die Karte'), findsNothing);
      // The answer of the service has no address, so the point has no name.
      expect(find.text('Punkt auf der Karte'), findsOneWidget);
      services.live.pause();
    });

    testWidgets('fits a small phone with big letters', (tester) async {
      await show(tester);
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final route = hill();
      await services.settings.addWeights([BodyWeight(DateTime(2026), 75)]);
      await services.navigation.start(
        joinRoutes(
          [route],
          id: 'r',
          name: 'Hügel',
          destination: route.destination,
          vias: [Via(Place('Ein Ort mit langem Namen', metres(900)), 9)],
        ),
      );
      await services.recorder.start(name: 'Hügel');
      openFocus(tester.element(find.byType(Scaffold).first)).ignore();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Pause').hitTestable(), findsOneWidget);
      expect(find.text('Beenden').hitTestable(), findsOneWidget);
      services.live.pause();
      services.recorder.discard().ignore();
      services.navigation.stop().ignore();
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tracker that nobody wears', (tester) async {
      health.state = HealthAccess.notGranted;
      await show(tester);
      final sensor = services.sensor as FakeSensor..name = 'Band';
      Future<void> sensorIs(SensorState state) async {
        sensor.stateController.add(sensor.state = state);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      sensor.controller.add(heart(0, 72).copyAt(DateTime.now()));
      await sensorIs(SensorState.connected);
      expect(find.text('72'), findsOneWidget);
      expect(find.byIcon(Icons.watch_off_outlined), findsNothing);
      expect(find.text('Weitere Werte sind ausgeblendet'), findsOneWidget);
      expect(find.text('Kein Fitness-Tracker verbunden'), findsNothing);

      await sensorIs(SensorState.notWorn);
      expect(find.textContaining('wird aber nicht getragen'), findsOneWidget);
      // The last value would look as if it still counted.
      expect(find.text('72'), findsNothing);
      await sensorIs(SensorState.noPulse);
      expect(find.textContaining('misst aber keinen Puls'), findsOneWidget);

      await services.recorder.start(name: 'Hügel');
      openFocus(tester.element(find.byType(Scaffold).first)).ignore();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Kein Puls messbar'), findsOneWidget);
      await sensorIs(SensorState.notWorn);
      expect(find.text('Nicht getragen'), findsOneWidget);
      expect(find.text('72'), findsNothing);
      services.live.pause();
      services.recorder.discard().ignore();
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an old heart rate from Health Connect', (tester) async {
      HealthSample measured(Duration ago) => HealthSample(
        kind: HealthKind.heartRate,
        time: DateTime.now().subtract(ago),
        value: 64,
        source: 'com.a',
      );
      health.samples = [measured(const Duration(minutes: 40))];
      await show(tester);
      expect(find.text('64'), findsOneWidget);
      expect(find.textContaining('nicht getragen'), findsNothing);

      health.samples = [measured(const Duration(hours: 5))];
      await services.live.refresh();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Gemessen vor 5 h'), findsOneWidget);
      expect(find.textContaining('nicht getragen'), findsOneWidget);
      services.live.pause();
    });

    testWidgets('no health values without the connection', (tester) async {
      final now = DateTime.now();
      health
        ..state = HealthAccess.notGranted
        ..names = {'com.a': 'Tracker-App'}
        ..samples = [
          for (final kind in [HealthKind.restingHeartRate, HealthKind.hrv])
            HealthSample(
              kind: kind,
              time: now.subtract(const Duration(hours: 1)),
              value: 57,
              source: 'com.a',
              device: 'Uhr X',
            ),
        ];
      await show(tester);
      expect(find.text('Kein Fitness-Tracker verbunden'), findsOneWidget);
      expect(find.textContaining('Gesundheitsdaten sind'), findsOneWidget);
      expect(find.text('Noch kein Puls.'), findsNothing);
      expect(find.text('Schritte'), findsNothing);
      expect(find.text('Ruhepuls'), findsNothing);

      health.state = HealthAccess.granted;
      await tester.tap(find.text('Zugriff erlauben'));
      await tester.pumpAndSettle();
      expect(find.text('Kein Fitness-Tracker verbunden'), findsNothing);
      expect(find.text('Ruhepuls'), findsOneWidget);
      expect(find.text('Schritte'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Werte von Uhr X, über Tracker-App'),
        100,
        scrollable: find.byType(Scrollable).at(1),
      );

      // Connected, but empty.
      health.samples = [];
      await services.live.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Kein Fitness-Tracker verbunden'), findsOneWidget);
      expect(find.text('Tracker einrichten'), findsOneWidget);
      expect(find.text('Schritte'), findsNothing);

      health.state = HealthAccess.notGranted;
      await services.live.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Kein Fitness-Tracker verbunden'), findsOneWidget);
      services.live.pause();
    });
  });
}
