import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/app.dart';
import 'package:openfitbike/controllers/indoor_ride.dart';
import 'package:openfitbike/controllers/recorder.dart';
import 'package:openfitbike/controllers/tour_library.dart';
import 'package:openfitbike/controllers/user_settings.dart';
import 'package:openfitbike/data/memory_store.dart';
import 'package:openfitbike/data/sqlite_store.dart';
import 'package:openfitbike/data/tour_files.dart';
import 'package:openfitbike/logic/effort.dart';
import 'package:openfitbike/logic/geo.dart';
import 'package:openfitbike/logic/given_tour.dart';
import 'package:openfitbike/logic/indoor_route.dart';
import 'package:openfitbike/logic/stats.dart';
import 'package:openfitbike/logic/tour_view.dart';
import 'package:openfitbike/logic/virtual_bike.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services.dart';
import 'package:openfitbike/services/bluetooth.dart';
import 'package:openfitbike/services/routing.dart';
import 'package:openfitbike/services/trainer.dart';
import 'package:openfitbike/ui/focus_screen.dart';
import 'package:openfitbike/ui/indoor_screen.dart';
import 'package:openfitbike/ui/ride_map.dart';
import 'package:openfitbike/ui/road_view.dart';
import 'package:openfitbike/ui/tour_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'focus_test.dart' show hill;
import 'helpers.dart';
import 'routing_test.dart' show metres;

/// A trainer on the other side of the connection.
class FakeLink implements TrainerLink {
  final sent = <List<int>>[];
  int opened = 0;

  /// So many of the next tries to connect fail.
  int failures = 0;
  bool takesCommands = true;

  /// What it answers to a kind of command, by default that it is fine.
  final answers = <int, List<int>>{};
  bool isSilent = false;

  /// Whether a command came before the last one was answered.
  bool hasOverlap = false;
  bool _isBusy = false;
  late void Function(Uint8List) onData;
  late void Function(Uint8List) onAnswer;
  late void Function() onLost;

  @override
  Stream<FoundSensor> search() =>
      Stream.value(const FoundSensor('d100', 'VANRYSEL D100'));

  @override
  Future<bool> open(
    String id, {
    required void Function(Uint8List) onData,
    required void Function(Uint8List) onAnswer,
    required void Function() onLost,
  }) async {
    if (failures > 0) {
      failures--;
      throw StateError('out of range');
    }
    opened++;
    this.onData = onData;
    this.onAnswer = onAnswer;
    this.onLost = onLost;
    return takesCommands;
  }

  @override
  Future<void> write(Uint8List command) async {
    hasOverlap |= _isBusy;
    _isBusy = true;
    sent.add(command);
    final kind = command.first;
    final planned = answers[kind];
    final result = planned == null || planned.isEmpty ? 1 : planned.removeAt(0);
    await Future<void>.delayed(Duration.zero);
    _isBusy = false;
    if (!isSilent) onAnswer(Uint8List.fromList([0x80, kind, result]));
  }

  @override
  Future<void> close() async {}

  void power(int watts) => onData(
    Uint8List.fromList([0x40, 0, 0x10, 0x0E, watts & 255, watts >> 8]),
  );
}

/// A trainer that does what the test says.
class FakeTrainer extends Trainer {
  final calls = <String>[];
  @override
  TrainerState state = TrainerState.off;
  @override
  String? name;
  @override
  int watts = 0;
  @override
  double? cadence;
  @override
  String? problem;
  @override
  int attempt = 0;
  String? refusal;

  void become(TrainerState value) {
    state = value;
    notifyListeners();
  }

  @override
  Stream<List<FoundSensor>> search() =>
      Stream.value(const [FoundSensor('d100', 'Van Rysel D100')]);
  @override
  Future<void> connect(FoundSensor trainer) async {
    if (refusal case final text?) throw SensorException(text);
    name = trainer.name;
    become(TrainerState.connected);
  }

  @override
  Future<void> reconnect() async => calls.add('reconnect');
  @override
  void climb(double gradient) =>
      calls.add('climb ${gradient.toStringAsFixed(1)}');
  @override
  void hold(int watts) => calls.add('hold $watts');
  @override
  Future<void> release() async {
    calls.add('release');
    become(TrainerState.off);
  }
}

double settledSpeed(double watts, double gradient) {
  final bike = VirtualBike(78)
    ..ride(600, watts: watts, gradientAt: (_) => gradient);
  return bike.speed * 3.6;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the loops of VeloRoom', () {
    test('are as long and as steep as there', () {
      expect(
        [for (final l in IndoorLoop.values) l.route.length],
        [8000, 12000, 14000],
      );
      expect(
        [for (final l in IndoorLoop.values) l.route.ascent.round()],
        [14, 150, 296],
      );
      expect(IndoorLoop.hills.route.gradients[150], closeTo(5.14, 1e-9));
      expect(IndoorLoop.pass.route.heights[500], closeTo(232.257, 1e-3));
      for (final loop in IndoorLoop.values) {
        final route = loop.route;
        expect(route.gradients.reduce(max), lessThanOrEqualTo(6.0001));
        // The end fits to the beginning.
        expect(route.heights.last, closeTo(route.heights.first, 1e-6));
        expect(route.heights.reduce(min), closeTo(18, 1e-6));
      }
    });

    test('have a closed shape with steps of equal length', () {
      for (final loop in IndoorLoop.values) {
        final points = loop.route.points;
        expect(distanceBetween(points.first, points.last), lessThan(0.5));
        for (var i = 1; i < points.length; i++) {
          expect(distanceBetween(points[i - 1], points[i]), closeTo(10, 0.5));
        }
      }
    });

    test('go on with the next lap', () {
      final route = IndoorLoop.pass.route;
      expect(
        route.gradientAt(route.length + 1234),
        closeTo(route.gradientAt(1234), 1e-9),
      );
      expect(
        route.heightAt(-5),
        closeTo(route.heightAt(route.length - 5), 1e-6),
      );
      // The far hills must not jump from one lap to the next.
      expect(
        route.bearingAt(route.length - 0.01),
        closeTo(route.bearingAt(route.length + 0.01), 0.001),
      );
      expect(route.climbAfter(0), closeTo(route.ascent, 1e-6));
      expect(route.climbAfter(route.length - 1), closeTo(0, 1));
      expect(route.toTop(1000), greaterThan(0));
      expect(route.toTop(9000), 0);
    });
  });

  group('a planned route', () {
    test('keeps its length, heights and climb', () {
      final route = IndoorRoute.of(hill());
      expect(route.isLoop, isFalse);
      expect(route.length, closeTo(2000, 1));
      expect(route.heightAt(0), closeTo(100, 1));
      expect(route.heightAt(1000), closeTo(150, 2));
      expect(route.gradientAt(1000), closeTo(10, 0.2));
      expect(route.ascent, closeTo(100, 1));
      expect(route.climbAfter(1000), closeTo(50, 2));
      expect(distanceBetween(route.positionAt(700), metres(700)), lessThan(1));
      // Flat and straight on behind the finish.
      expect(route.gradientAt(2500), 0);
      expect(route.heightAt(2500), route.heights.last);
      expect(route.positionAt(9999), route.points.last);
    });

    test('without heights is flat, and holes are bridged', () {
      final flat = IndoorRoute.of(hill(heights: List.filled(21, null)));
      expect(flat.hasHeights, isFalse);
      expect(flat.gradients.toSet(), {0.0});
      final holes = IndoorRoute.of(
        hill(
          heights: [
            for (var i = 0; i <= 20; i++) i % 5 == 0 ? 100.0 + i : null,
          ],
        ),
      );
      expect(holes.hasHeights, isTrue);
      expect(holes.gradientAt(1000), closeTo(1, 0.05));
    });

    test('bends to the right side, but never too sharply', () {
      PlannedRoute corner(double east) => plainRoute(
        GivenTour(
          name: 'Ecke',
          sport: Sport.cycling,
          points: [metres(0), metres(500), metres(500, east)],
        ),
      );
      final right = IndoorRoute.of(corner(500));
      expect(right.curves.reduce(max), inInclusiveRange(0.002, 0.008));
      expect(right.curves.reduce(min), closeTo(0, 1e-6));
      final left = IndoorRoute.of(corner(-500));
      expect(left.curves.reduce(min), inInclusiveRange(-0.008, -0.002));
    });

    test('may be very short', () {
      final tiny = plainRoute(
        GivenTour(
          name: 'kurz',
          sport: Sport.cycling,
          points: [metres(0), metres(6)],
        ),
      );
      final route = IndoorRoute.of(tiny);
      expect(route.length, closeTo(6, 0.1));
      expect(route.positionAt(3), isNotNull);
    });
  });

  test('the virtual bike rides as in VeloRoom', () {
    // Calculated with the code of VeloRoom.
    expect(settledSpeed(200, 0), closeTo(33.108, 1e-3));
    expect(settledSpeed(200, 6), closeTo(12.171, 1e-3));
    expect(settledSpeed(0, 0), 0);
    expect(settledSpeed(2000, -6), 72);
    expect(PowerZone.of(100, 200), PowerZone.easy);
    expect(PowerZone.of(200, 200), PowerZone.threshold);
    expect(PowerZone.of(900, 200), PowerZone.maximum);
  });

  group('the protocol', () {
    test('finds power and cadence behind all other fields', () {
      // The same packet as in the test of VeloRoom: every field is there.
      final all = parseTrainerData(
        Uint8List.fromList([
          0xFE, 0x03, 0xAC, 0x0D, 1, 0, 180, 0, 1, 0, 9, 9, 9, 7, 0, //
          0xFA, 0, 2, 0, 1, 0, 2, 0, 3, 140, 0, 0,
        ]),
      );
      expect(all.watts, 250);
      expect(all.cadence, 90);
      final d100 = parseTrainerData(
        Uint8List.fromList([0x40, 0, 0x10, 0x0E, 0x2C, 1]),
      );
      expect(d100.watts, 300);
      expect(d100.cadence, isNull);
      // Without the speed, and cut off.
      expect(
        parseTrainerData(Uint8List.fromList([0x41, 0, 200, 0])).watts,
        200,
      );
      expect(parseTrainerData(Uint8List.fromList([0x40, 0, 1])).watts, isNull);
      expect(parseTrainerData(Uint8List(0)).watts, isNull);
    });

    test('writes gradient and power like VeloRoom', () {
      expect(TrainerCommand.climb(-3.25), [0x11, 0, 0, 0xBB, 0xFE, 40, 51]);
      expect(TrainerCommand.hold(250), [0x05, 0xFA, 0]);
    });
  });

  group('the trainer', () {
    late FakeLink link;
    late FtmsTrainer trainer;
    const d100 = FoundSensor('d100', 'VANRYSEL D100');
    const second = Duration(milliseconds: 20);
    Future<void> wait([double seconds = 1]) =>
        Future<void>.delayed(second * seconds);

    setUp(() {
      link = FakeLink();
      trainer = FtmsTrainer(link, second);
    });

    test('takes one command after the other, only the newest', () async {
      await trainer.connect(d100);
      for (final gradient in [1.0, 2.0, 3.0, 9.0]) {
        trainer.climb(gradient);
      }
      await wait();
      expect(link.hasOverlap, isFalse);
      // Control, start, and of the gradients the last, at most 6 %.
      expect(link.sent, [
        [0x00],
        [0x07],
        TrainerCommand.climb(6),
      ]);
      link.power(210);
      expect(trainer.watts, 210);
      // Silence means that nobody pedals.
      await wait(4);
      expect(trainer.watts, 0);

      link.sent.clear();
      await trainer.release();
      expect(link.sent, [
        TrainerCommand.climb(0),
        [0x08, 1],
      ]);
      expect(trainer.state, TrainerState.off);
      expect(trainer.name, isNull);
    });

    test('asks for control again when it was taken away', () async {
      await trainer.connect(d100);
      await wait();
      link.sent.clear();
      link.answers[0x11] = [5];
      trainer.climb(2);
      await wait();
      expect(link.sent, [
        TrainerCommand.climb(2),
        [0x00],
        TrainerCommand.climb(2),
      ]);
    });

    test('tells what the trainer does not take', () async {
      await trainer.connect(d100);
      link.answers[0x05] = [2];
      trainer.hold(150);
      await wait();
      expect(trainer.problem, contains('keine Zielleistung'));

      link = FakeLink()..takesCommands = false;
      trainer = FtmsTrainer(link, second);
      await trainer.connect(d100);
      trainer.climb(3);
      await wait();
      expect(link.sent, isEmpty);
      expect(trainer.problem, contains('nicht steuern'));
    });

    test('goes on without an answer', () async {
      link.isSilent = true;
      await trainer.connect(d100);
      trainer.climb(2);
      await wait(8);
      expect(link.sent.last, TrainerCommand.climb(2));
    });

    test('comes back after a lost connection', () async {
      await trainer.connect(d100);
      await wait();
      link.power(200);
      link.failures = 2;
      link.onLost();
      expect(trainer.state, TrainerState.lost);
      expect(trainer.watts, 0);
      await wait(12);
      expect(trainer.state, TrainerState.connected);
      expect(link.opened, 2);
    });

    test('gives up in the end, until the user asks', () async {
      await trainer.connect(d100);
      link.failures = Trainer.tries;
      link.onLost();
      await wait(25);
      expect(trainer.state, TrainerState.gone);
      await trainer.reconnect();
      expect(trainer.state, TrainerState.connected);
    });

    test('tells when connecting fails, and stays away after that', () async {
      link.failures = 1;
      await expectLater(trainer.connect(d100), throwsA(isA<SensorException>()));
      expect(trainer.state, TrainerState.off);
      // Ended while it was trying again.
      await trainer.connect(d100);
      link.onLost();
      await trainer.release();
      await wait(5);
      expect(trainer.state, TrainerState.off);
      expect(link.opened, 1);
    });
  });

  group('a ride', () {
    late MemoryStore store;
    late Recorder recorder;
    late FakeTrainer trainer;
    late IndoorRide ride;
    late DateTime now;
    late TourLibrary library;

    setUp(() {
      store = MemoryStore();
      library = TourLibrary(store, FakeHealth()..state = .notGranted);
      recorder = Recorder(
        store,
        library,
        // GPS would fail.
        FakeLocation()..problem = 'kein GPS',
        FakeSensor(),
      );
      trainer = FakeTrainer()..state = TrainerState.connected;
      now = DateTime.now();
      ride = IndoorRide(trainer, recorder, () => now);
      addTearDown(ride.stop);
    });

    Future<void> go(int seconds) async {
      for (var i = 0; i < seconds * 10; i++) {
        now = now.add(const Duration(milliseconds: 100));
        ride.advance(0.1);
      }
      await pumpEventQueue();
    }

    test('on a loop becomes a tour with power', () async {
      expect(
        await ride.start(IndoorLoop.hills.route, weight: 75, threshold: 200),
        isNull,
      );
      trainer.watts = 200;
      await go(300);
      expect(ride.position, greaterThan(1000));
      expect(recorder.stats.distance, closeTo(ride.position, 15));
      expect(recorder.snapshot!.power, closeTo(200, 1));
      // Uphill, and the trainer knows it.
      expect(trainer.calls.first, startsWith('climb'));
      expect(trainer.calls.length, lessThan(301));

      final tour = (await recorder.stop())!;
      await ride.stop();
      expect(trainer.calls.last, 'release');
      expect(tour.indoor, isTrue);
      expect(tour.bike, isNull);
      expect(tour.power, closeTo(200, 1));
      expect(isNowhere(tour), isTrue);
      // A kilojoule on the pedals for a kilocalorie.
      expect(
        estimateEnergy(tour, const Body()),
        closeTo(0.2 * tour.moving.inSeconds, 1),
      );
      final data = (await library.load(tour.id))!;
      final view = TourView.of(data, const Body(weight: 75));
      expect(view.maxPower, 200);
      expect(view.averagePower, tour.power);
      await library.completeSummaries(BikeKind.trekking);
      expect(library.tours.single.bike, isNull);
    });

    test('rests in a pause', () async {
      await ride.start(IndoorLoop.canal.route, threshold: 200);
      trainer.watts = 200;
      await go(20);
      await recorder.pause();
      final before = ride.position;
      await go(20);
      expect(ride.position, before);
      expect(ride.speed, 0);
      expect(double.parse(trainer.calls.last.split(' ').last), closeTo(0, 0.1));
      await recorder.resume();
      await go(5);
      expect(ride.position, greaterThan(before));
    });

    test('ends at the finish of a planned route', () async {
      await ride.start(IndoorRoute.of(hill()), threshold: 200);
      trainer.watts = 600;
      await go(600);
      expect(ride.arrived, isTrue);
      expect(ride.position, closeTo(2000, 1));
      expect(ride.speed, 0);
      expect(trainer.calls, contains('climb 6.0'), reason: 'no steeper');
      expect(trainer.calls.last, 'climb 0.0');
      final tour = (await recorder.stop())!;
      expect(tour.distance, closeTo(2000, 15));
      expect(tour.ascent, closeTo(100, 8));
      expect(isNowhere(tour), isFalse);
    });

    test('changes the resistance', () async {
      await ride.start(IndoorLoop.canal.route, threshold: 200);
      trainer.watts = 150;
      await go(30);
      ride.adjust(1);
      ride.adjust(1);
      expect(ride.offset, 1);
      trainer.calls.clear();
      await go(2);
      expect(trainer.calls, isNotEmpty);

      trainer.calls.clear();
      ride.choose(Resistance.power);
      await go(1);
      expect(trainer.calls, ['hold 150']);
      ride.adjust(-1);
      await go(2);
      expect(trainer.calls.last, 'hold 145');

      // After a new connection the trainer knows nothing any more.
      trainer.calls.clear();
      trainer.become(TrainerState.lost);
      await go(2);
      expect(trainer.calls, isEmpty);
      trainer.become(TrainerState.connected);
      await go(1);
      expect(trainer.calls, ['hold 145']);
    });

    test('without a trainer saves nothing', () async {
      await ride.start(IndoorLoop.canal.route, threshold: 200, isTrial: true);
      await go(60);
      expect(ride.speed, greaterThan(5));
      ride.adjust(1);
      expect(ride.trialPower, 190);
      expect(await store.unfinishedTours(), isEmpty);
      await recorder.discard();
      await ride.stop();
      expect(await store.tours(), isEmpty);
      expect(trainer.calls, isEmpty);
    });

    test('does not start during a tour', () async {
      await ride.start(IndoorLoop.canal.route, threshold: 200);
      final problem = await ride.start(IndoorLoop.pass.route, threshold: 200);
      expect(problem, isNotNull);
      expect(ride.route, IndoorLoop.canal.route);
    });
  });

  group('the tour', () {
    final track = [
      for (var s = 0; s <= 60; s++)
        TrackPoint(
          time: at(s),
          lat: s * 5 / 111195.08,
          lon: 0,
          speed: 5,
          power: 150.0 + s,
        ),
    ];
    final data = TourData(
      summarize(
        Tour(
          id: 'i',
          name: 'Kanalrunde',
          sport: Sport.cycling,
          start: at(0),
          end: at(60),
          indoor: true,
        ),
        track,
        const [],
      ),
      track,
      const [],
    );

    test('survives the database', () async {
      sqfliteFfiInit();
      final store = await SqliteStore.open(
        factory: databaseFactoryFfiNoIsolate,
        path: inMemoryDatabasePath,
      );
      await store.insert(data);
      final loaded = (await store.load('i'))!;
      expect(loaded.tour.indoor, isTrue);
      expect(loaded.tour.power, closeTo(180, 1));
      expect(loaded.track.last.power, 210);
      await store.close();
    });

    test('survives both kinds of files', () {
      for (final format in ExportFormat.values) {
        final read = TourFiles.decode(TourFiles.encode([data], format)).single;
        expect(read.tour.indoor, isTrue, reason: format.name);
        expect(read.tour.power, closeTo(180, 1));
        expect(read.track.last.power, 210);
      }
      // Files of version 1.13 have neither.
      final json = jsonDecode(TourFiles.toJson([data])) as Map<String, dynamic>;
      final tour = (json['tours'] as List).single as Map<String, dynamic>
        ..remove('indoor');
      for (final p in tour['track'] as List) {
        (p as List).removeLast();
      }
      final old = TourFiles.decode(utf8.encode(jsonEncode(json))).single;
      expect(old.tour.indoor, isFalse);
      expect(old.tour.power, isNull);
    });
  });

  group('on the screen', () {
    late AppServices services;
    late FakeTrainer trainer;

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(1080, 2340),
      double letters = 1,
    }) async {
      final cache = Directory.systemTemp.createTempSync('openfitbike');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => cache.path,
      );
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 2.75;
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      trainer = FakeTrainer();
      services = AppServices(
        store: MemoryStore(),
        health: FakeHealth()..state = .notGranted,
        sensor: FakeSensor(),
        location: FakeLocation(),
        trainer: trainer,
        routing: RoutingService(
          client: MockClient((_) async => http.Response('', 500)),
        ),
      );
      // There is no map engine in tests.
      services.settings.map = MapKind.classic;
      await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
      await tester.pump();
      await tester.tap(find.text('Planen'));
      await tester.pumpAndSettle();
    }

    /// The road never settles.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        // Cancelled streams end outside of the test's own time.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
    }

    Future<void> start(WidgetTester tester, String choice) async {
      await tester.tap(find.text('Indoor-Fahrt starten'));
      await settle(tester);
      await tester.ensureVisible(find.text(choice));
      await tester.tap(find.text(choice));
      await settle(tester);
    }

    testWidgets('a loop from choosing to the summary', (tester) async {
      await open(tester);
      expect(find.byType(RideMap), findsOneWidget);
      await tester.tap(find.text('Indoor'));
      await tester.pumpAndSettle();
      // The loops need no map.
      expect(find.byType(RideMap), findsNothing);
      for (final name in ['Kanalrunde', 'Hügelland', 'Passstraße']) {
        expect(find.text(name), findsOneWidget);
      }
      await tester.tap(find.text('Passstraße'));
      await tester.pumpAndSettle();
      await start(tester, 'Van Rysel D100');
      expect(find.byType(IndoorScreen), findsOneWidget);
      expect(find.byType(RoadView), findsOneWidget);
      expect(find.text('Runde 1'), findsOneWidget);
      expect(find.text('Tritt los'), findsOneWidget);

      trainer.watts = 220;
      for (var i = 0; i < 100; i++) {
        services.indoor.advance(0.1);
      }
      await settle(tester);
      // In the sign on the road, and as the mean.
      expect(find.text('220 W'), findsNWidgets(2));
      expect(find.text('Zone 5, hart'), findsOneWidget);
      expect(find.textContaining('in dieser Runde'), findsOneWidget);
      await tester.tap(find.byTooltip('Schwerer'));
      await settle(tester);
      expect(find.text('+0,5 %'), findsOneWidget);
      await tester.tap(find.text('Zielleistung'));
      await settle(tester);
      expect(services.indoor.mode, Resistance.power);

      trainer.become(TrainerState.gone);
      await settle(tester);
      await tester.tap(find.text('Neu verbinden'));
      expect(trainer.calls.last, 'reconnect');
      trainer.become(TrainerState.connected);

      // Leaves it running, and the bar leads back.
      await goBack(tester);
      await settle(tester);
      expect(find.byType(IndoorScreen), findsNothing);
      await tester.tap(find.text('Indoor-Fahrt läuft'));
      await settle(tester);
      expect(find.byType(IndoorScreen), findsOneWidget);
      expect(find.byType(FocusScreen), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Beenden'));
      await settle(tester);
      await tester.tap(find.text('Speichern'));
      await settle(tester);
      await settle(tester);
      expect(find.byType(TourScreen), findsOneWidget);
      expect(find.textContaining('Indoor'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(TourScreen),
          matching: find.byType(RideMap),
        ),
        findsNothing,
      );
      expect(find.text('Noch einmal fahren'), findsNothing);
      expect(services.indoor.active, isFalse);
      expect(trainer.calls.last, 'release');
      expect(tester.takeException(), isNull);
      services.live.pause();
    });

    testWidgets('a planned route, and it is not for hikes', (tester) async {
      await open(tester);
      services.again.value = GivenTour(
        name: 'Hügel',
        sport: Sport.cycling,
        points: [for (var i = 0; i <= 20; i++) metres(i * 100)],
        elevations: [for (var i = 0; i <= 20; i++) 100.0 + 2 * i],
      );
      await tester.pumpAndSettle();
      expect(find.text('Navigation starten'), findsOneWidget);
      await tester.tap(find.text('Indoor'));
      await tester.pumpAndSettle();
      // What was planned stays.
      expect(find.byType(RideMap), findsOneWidget);
      expect(find.text('Navigation starten'), findsNothing);
      expect(find.text('Tour dabei aufzeichnen'), findsNothing);
      await start(tester, 'Ohne Rolle ausprobieren');
      expect(find.text('Probefahrt'), findsOneWidget);
      for (var i = 0; i < 9000; i++) {
        services.indoor.advance(0.1);
      }
      await settle(tester);
      expect(find.text('Ziel erreicht'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Beenden'));
      await settle(tester);
      expect(find.textContaining('nichts gespeichert'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Beenden').last);
      await settle(tester);
      expect(find.byType(IndoorScreen), findsNothing);
      expect(services.recorder.active, isFalse);
      expect(services.library.tours, isEmpty);

      await services.settings.chooseSport(Sport.hiking);
      await tester.pumpAndSettle();
      expect(find.text('Indoor'), findsNothing);
      expect(find.text('Navigation starten'), findsOneWidget);
      services.live.pause();
    });

    testWidgets('tells when the trainer cannot be connected', (tester) async {
      await open(tester);
      await tester.tap(find.text('Indoor'));
      await tester.pumpAndSettle();
      trainer.refusal = 'Die Verbindung hat nicht geklappt.';
      await start(tester, 'Van Rysel D100');
      expect(find.text(trainer.refusal!), findsOneWidget);
      expect(find.byType(IndoorScreen), findsNothing);
      expect(services.recorder.active, isFalse);
      services.live.pause();
    });

    testWidgets('fits small displays and big letters', (tester) async {
      await open(tester, size: const Size(880, 1560), letters: 1.6);
      await tester.tap(find.text('Indoor'));
      await tester.pumpAndSettle();
      await start(tester, 'Van Rysel D100');
      trainer.watts = 180;
      trainer.cadence = 85;
      services.indoor.advance(1);
      await settle(tester);
      expect(find.byType(RoadView), findsOneWidget);
      expect(tester.getSize(find.byType(RoadView)).height, greaterThan(100));
      expect(tester.takeException(), isNull);
      unawaited(services.recorder.discard());
      unawaited(services.indoor.stop());
      services.live.pause();
      await settle(tester);
    });
  });
}
