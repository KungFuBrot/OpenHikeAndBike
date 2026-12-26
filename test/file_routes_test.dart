import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/app.dart';
import 'package:openfitbike/controllers/tour_library.dart';
import 'package:openfitbike/controllers/user_settings.dart';
import 'package:openfitbike/data/memory_store.dart';
import 'package:openfitbike/data/sqlite_store.dart';
import 'package:openfitbike/logic/given_tour.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services.dart';
import 'package:openfitbike/services/phone_system.dart';
import 'package:openfitbike/services/routing.dart';
import 'package:openfitbike/services/tour_finder.dart';
import 'package:openfitbike/ui/ride_map.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

Uint8List gpx(
  String name, {
  String tag = 'trk',
  List<double> places = const [0, 500, 1000, 1500],
}) {
  final point = tag == 'trk' ? 'trkpt' : 'rtept';
  final points = [
    for (final m in places)
      '<$point lat="${52 + m / 111195}" lon="13"><ele>50</ele></$point>',
  ].join();
  return Uint8List.fromList(
    utf8.encode(
      '<gpx><$tag><name>$name</name>'
      '${tag == 'trk' ? '<trkseg>$points</trkseg>' : points}</$tag></gpx>',
    ),
  );
}

/// Hands over files like Android does.
class SharingPhone extends NoSystem {
  late void Function(List<SharedFile> files) share;
  @override
  void receiveFiles(void Function(List<SharedFile> files) onFiles) =>
      share = onFiles;
}

void main() {
  group('The library', () {
    late TourLibrary library;
    setUp(() => library = TourLibrary(MemoryStore(), FakeHealth()));

    test('keeps each GPX tour once', () async {
      final first = await library.importRoute(gpx('Seerunde'), 'a.gpx');
      final again = await library.importRoute(gpx('Seerunde'), 'b.gpx');
      expect(again.fileId, first.fileId);
      expect(library.fileRoutes.single.name, 'Seerunde');
      expect(library.fileRoutes.single.isFromFile, isTrue);

      // Another way with the same name, and the same way with another one.
      await library.importRoute(gpx('Seerunde', places: [0, 900]), 'a.gpx');
      await library.importRoute(gpx('Zum Bäcker'), 'a.gpx');
      expect(library.fileRoutes, hasLength(3));
      expect(
        () => library.importRoute(Uint8List.fromList([1, 2]), 'x.gpx'),
        throwsFormatException,
      );
      expect(library.fileRoutes, hasLength(3));
    });

    test('takes a file without times as a way to follow', () async {
      final result = await library.importFile(gpx('Seerunde'), 'a.gpx');
      expect(result.routes, 1);
      expect(result.added, 0);
      expect(library.tours, isEmpty);
      expect(library.fileRoutes.single.name, 'Seerunde');
    });
  });

  test('a way with only single places stays one in the database', () async {
    sqfliteFfiInit();
    final store = await SqliteStore.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    );
    final library = TourLibrary(store, FakeHealth());
    final tour = await library.importRoute(
      gpx('Lose', tag: 'rte', places: [0, 2000, 5000]),
      'a.gpx',
    );
    expect(tour.loose, isTrue);
    final saved = GivenTour.of((await store.routes()).single);
    expect(saved.loose, isTrue);
    expect(saved.fileId, tour.fileId);
    expect(saved.points, tour.points);
    // Its line stays the file's with another sport. The way back would
    // replace it in the library, so that is a route of its own.
    expect(saved.withSport(Sport.hiking).fileId, tour.fileId);
    expect(saved.reversed.fileId, isNull);
    await store.close();
  });

  test('shared files come from Android once it says so', () async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const system = MethodChannel('openfitbike/system');
    var waiting = <Map<String, Object?>>[
      {'name': 'a.gpx', 'bytes': gpx('Seerunde')},
    ];
    messenger.setMockMethodCallHandler(system, (call) async {
      expect(call.method, 'takeFiles');
      final files = waiting;
      waiting = [];
      return files;
    });
    final received = <List<SharedFile>>[];
    AndroidSystem().receiveFiles(received.add);
    await pumpEventQueue();
    // Those that started the app.
    expect(received.single.single.name, 'a.gpx');
    expect(received.single.single.bytes, gpx('Seerunde'));

    Future<void> arrive() => messenger.handlePlatformMessage(
      system.name,
      system.codec.encodeMethodCall(const MethodCall('filesArrived')),
      (_) {},
    );
    waiting = [
      {'name': '', 'bytes': null},
      {'name': 'b.gpx', 'bytes': gpx('Bergweg')},
    ];
    await arrive();
    expect(received, hasLength(2));
    expect(received.last.first, (name: '', bytes: null));
    expect(received.last.last.name, 'b.gpx');
    // Nothing new is no reason to do anything.
    await arrive();
    expect(received, hasLength(2));
    messenger.setMockMethodCallHandler(system, null);
  });

  late AppServices services;
  late SharingPhone phone;

  Future<void> prepare(WidgetTester tester) async {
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
      health: FakeHealth(),
      sensor: FakeSensor(),
      location: FakeLocation(),
      phone: phone = SharingPhone(),
      routing: RoutingService(
        client: MockClient((_) async => http.Response('busy', 400)),
        retryPause: Duration.zero,
        loadProfile: () async => throw StateError('none'),
      ),
      finder: TourFinder(
        retryPause: Duration.zero,
        client: MockClient((_) async => http.Response('{"elements":[]}', 200)),
      ),
    );
    services.settings.map = MapKind.classic;
  }

  testWidgets('files from another app', (tester) async {
    await prepare(tester);
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pumpAndSettle();
    // The user is somewhere else in the app.
    await tester.tap(find.text('Touren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Einstellungen und Körperdaten').first);
    await tester.pumpAndSettle();
    expect(find.text('Darstellung'), findsOneWidget);

    // One tour opens for planning.
    phone.share([(name: 'a.gpx', bytes: gpx('Seerunde'))]);
    await tester.pumpAndSettle();
    expect(find.text('Darstellung'), findsNothing);
    expect(find.text('Seerunde'), findsOneWidget);
    expect(find.text('Navigation starten').hitTestable(), findsOneWidget);
    expect(services.library.fileRoutes, hasLength(1));

    // The same one again changes nothing in the list.
    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();
    phone.share([(name: 'a.gpx', bytes: gpx('Seerunde'))]);
    await tester.pumpAndSettle();
    expect(find.text('Navigation starten').hitTestable(), findsOneWidget);
    expect(services.library.fileRoutes, hasLength(1));

    // Several go to the list, and the user hears about the broken one.
    phone.share([
      (name: 'b.gpx', bytes: gpx('Bergweg', places: [0, 700])),
      (name: 'c.gpx', bytes: gpx('Talweg', places: [0, 800])),
      (name: 'd.gpx', bytes: null),
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 Touren gespeichert.'), findsOneWidget);
    expect(find.textContaining('d.gpx: Die Datei ist nicht'), findsOneWidget);
    expect(services.library.fileRoutes, hasLength(3));

    // What is no GPX file is only refused.
    phone.share([
      (name: 'x.bin', bytes: Uint8List.fromList(const [0, 200])),
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('x.bin: Die Datei ist keine'), findsOneWidget);
    expect(services.library.fileRoutes, hasLength(3));
    expect(tester.takeException(), isNull);
    services.live.pause();
  });

  testWidgets('a GPX tour can be chosen again and deleted', (tester) async {
    await prepare(tester);
    for (var i = 1; i <= 5; i++) {
      await services.library.importRoute(gpx('Tour $i'), 'a.gpx');
    }
    await services.library.importRoute(
      gpx('Bergweg', places: [0, 700, 1600]),
      'b.gpx',
      sport: Sport.hiking,
    );
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pump();
    await tester.tap(find.text('Planen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fertige Tour suchen'));
    await tester.pumpAndSettle();
    expect(find.text('Deine GPX-Touren'), findsOneWidget);
    await tester.tap(find.text('Alle 6 zeigen'));
    await tester.pumpAndSettle();
    expect(find.text('Weniger zeigen'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Deleting can be taken back.
    final row = find.ancestor(
      of: find.text('Tour 3'),
      matching: find.byType(InkWell),
    );
    await tester.tap(
      find.descendant(of: row.first, matching: find.byTooltip('Tour löschen')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tour 3'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(find.text('Tour 3'), findsOneWidget);

    // The map comes first, with what the file knows below it.
    await tester.tap(find.text('Bergweg'));
    await tester.pumpAndSettle();
    expect(find.byType(RideMap), findsOneWidget);
    expect(find.text('1,6 km'), findsOneWidget);
    expect(find.text('50 m'), findsOneWidget);
    expect(find.text('Höhenprofil'), findsOneWidget);
    // Nothing about a file goes to Wikipedia.
    expect(find.text('Infos und Bilder', skipOffstage: false), findsNothing);
    expect(tester.takeException(), isNull);

    // Chosen again, it brings its sport along and counts as saved.
    await tester.tap(find.text('Tour planen'));
    await tester.pumpAndSettle();
    expect(find.text('Navigation starten'), findsOneWidget);
    expect(find.text('Bergweg'), findsOneWidget);
    expect(find.text('1,6 km'), findsOneWidget);
    expect(find.text('Gespeichert'), findsOneWidget);
    expect(services.settings.sport, Sport.hiking);

    // The other direction is a route of its own.
    await tester.ensureVisible(find.text('Andere Richtung'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Andere Richtung'));
    await tester.pumpAndSettle();
    expect(find.text('Speichern'), findsOneWidget);
    expect(services.library.fileRoutes, hasLength(6));

    // The saved routes show them too.
    await tester.tap(find.byTooltip('Gespeicherte Routen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('aus GPX-Datei'), findsWidgets);
    expect(tester.takeException(), isNull);
    services.live.pause();
  });
}
