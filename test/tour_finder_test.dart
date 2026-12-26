import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/app.dart';
import 'package:openfitbike/controllers/user_settings.dart';
import 'package:openfitbike/data/memory_store.dart';
import 'package:openfitbike/logic/stitch.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services.dart';
import 'package:openfitbike/services/routing.dart';
import 'package:openfitbike/services/tour_finder.dart';
import 'package:openfitbike/services/tour_guide.dart';
import 'package:openfitbike/ui/photo_screen.dart';
import 'package:openfitbike/ui/ride_map.dart';
import 'package:openfitbike/ui/tour_info_screen.dart';
import 'package:openfitbike/ui/tour_preview_screen.dart';
import 'package:openfitbike/ui/way_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'given_tour_test.dart' show alongPlaces;
import 'helpers.dart';
import 'tour_guide_test.dart' show FakeWiki;

void main() {
  testWidgets('finds a signposted way, shows it and guides along it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final cache = Directory.systemTemp.createTempSync('openfitbike');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    // A small phone.
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final list = File('test/fixtures/overpass_list.json').readAsStringSync();
    final way = File('test/fixtures/overpass_way.json').readAsStringSync();
    final line = stitch(
      parseParts(jsonDecode(way)['elements'][0]['members'] as List),
      name: '',
      sport: Sport.hiking,
    )!.points;
    final queries = <String>[];
    var busy = true;
    var lineIsBusy = true;
    Map<String, Object> place(String title, LatLng at) => {
      'title': title,
      'lat': at.latitude,
      'lon': at.longitude,
    };
    final wiki = FakeWiki(
      places: [
        place('Kramerplateauweg', line[line.length ~/ 3]),
        place('Pflegersee', line[line.length ~/ 2]),
      ],
      pages: {
        'Pflegersee': {
          'description':
              'künstlich gestauter See in den Ammergauer Alpen, im Sommer ein '
              'Badesee und im Winter manchmal eine Eisbahn für Anfänger',
          'pageimage': 'Pflegersee_2011.jpg',
        },
      },
      photos: [place('File:Blick zum Waxenstein.jpg', line[2])],
      articles: {
        'Kramerplateauweg': {'extract': 'Der Weg führt am Kramer entlang.'},
        'Pflegersee': {'extract': 'Der Pflegersee liegt bei Garmisch.'},
      },
    );
    final here = TrackPoint(time: DateTime.now(), lat: 47.505, lon: 11.08);
    final services = AppServices(
      store: MemoryStore(),
      health: FakeHealth(),
      sensor: FakeSensor(),
      location: FakeLocation()
        ..known = here
        ..now = Future.value(here),
      routing: RoutingService(
        retryPause: Duration.zero,
        loadProfile: () async => throw StateError('none'),
        client: MockClient(
          (r) async => r.url.host.contains('brouter') && !busy
              ? alongPlaces(
                  r.url,
                  tags: 'highway=path sac_scale=alpine_hiking',
                  line: line,
                )
              : http.Response('busy', 400),
        ),
      ),
      finder: TourFinder(
        retryPause: Duration.zero,
        client: MockClient((r) async {
          final query = r.bodyFields['data']!;
          queries.add(query);
          final isLine = query.contains('out geom');
          if (isLine && lineIsBusy) return http.Response('busy', 504);
          return http.Response.bytes(utf8.encode(isLine ? way : list), 200);
        }),
      ),
      guide: TourGuide(client: wiki.client, patience: Duration.zero),
    );
    // There is no map engine in tests.
    services.settings.map = MapKind.classic;
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pump();
    await tester.tap(find.text('Planen'));
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Fertige Tour suchen'));
    expect(find.text('GPX-Datei öffnen'), findsOneWidget);
    expect(find.text('Ausgeschilderte Radwege'), findsOneWidget);
    expect(queries.single, contains('bicycle|mtb'));

    await tester.tap(find.byTooltip('Wandern').last);
    await tester.pumpAndSettle();
    expect(find.text('Ausgeschilderte Wanderwege'), findsOneWidget);
    expect(queries.last, contains('around:5000,47.51,11.08'));
    expect(tester.takeException(), isNull);

    // Short ways only.
    final long = find.text('Panoramaweg Grainau', skipOffstage: false);
    await tap(find.text('8–20 km'));
    expect(long, findsOneWidget);
    await tap(find.text('bis 8 km'));
    expect(long, findsNothing);

    final entry = find.text('Kramerplateauweg');
    await tester.scrollUntilVisible(
      entry,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(entry);
    await tester.pumpAndSettle();

    // The page of the way, first without its line.
    expect(find.byType(TourPreviewScreen), findsOneWidget);
    expect(find.textContaining('gerade überlastet'), findsOneWidget);
    expect(find.byType(RideMap).hitTestable(), findsNothing);
    FilledButton plan() => tester.widget(
      find.ancestor(
        of: find.text('Tour planen'),
        matching: find.bySubtype<FilledButton>(),
      ),
    );
    expect(plan().onPressed, isNull);
    lineIsBusy = false;
    await tap(find.text('Noch einmal versuchen'));
    expect(plan().onPressed, isNotNull);

    // The map takes the upper half, the most important numbers are below it.
    final map = tester.getRect(find.byType(RideMap).hitTestable());
    expect(map.width, 360);
    expect(map.height, greaterThan(200));
    expect(find.text('6,6 km').hitTestable(), findsOneWidget);
    expect(find.text('Anstieg').hitTestable(), findsOneWidget);
    // BRouter is busy, so only the line is known.
    await tester.scrollUntilVisible(
      find.textContaining('nur die Linie bekannt'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Für diese Tour nicht bekannt.'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Karte vergrößern'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(RideMap).hitTestable()).height,
      greaterThan(map.height * 1.8),
    );
    await tester.tap(find.byTooltip('Karte verkleinern'));
    await tester.pumpAndSettle();

    // Texts and pictures wait behind their own entry. Until then nobody asks
    // Wikipedia.
    expect(wiki.asked, isEmpty);
    await tester.scrollUntilVisible(
      find.text('Infos und Bilder'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(find.text('Infos und Bilder'));
    expect(find.text('Der Weg führt am Kramer entlang.'), findsOneWidget);
    // The pictures are a list of their own in it.
    final page = find
        .descendant(
          of: find.byType(TourInfoScreen),
          matching: find.byType(ListView),
        )
        .first;
    await tester.drag(page, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.textContaining('Urheber und Lizenz'), findsOneWidget);
    // The article about the way is not one of its sights.
    expect(find.widgetWithText(ListTile, 'Kramerplateauweg'), findsNothing);
    expect(tester.takeException(), isNull);

    expect(find.textContaining('bei km '), findsOneWidget);
    await tap(find.text('Pflegersee'));
    expect(find.text('Der Pflegersee liegt bei Garmisch.'), findsOneWidget);
    expect(find.text('Auf Wikipedia weiterlesen'), findsOneWidget);
    await tester.tapAt(const Offset(180, 20));
    await tester.pumpAndSettle();

    // Pictures name author and licence.
    await tester.drag(page, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PhotoView).first);
    await tester.pumpAndSettle();
    expect(find.text('Blick zum Waxenstein'), findsOneWidget);
    expect(find.text('Foto: Ada'), findsOneWidget);
    expect(find.text('CC BY-SA 4.0'), findsOneWidget);
    // Slowly, like a finger: enlarging pictures must not get in the way.
    await tester.timedDrag(
      find.byType(PageView),
      const Offset(-250, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 von 2'), findsOneWidget);
    expect(find.text('Pflegersee'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await goBack(tester);
    await tester.pumpAndSettle();
    await goBack(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tour planen'));
    await tester.pumpAndSettle();

    // Back on the planning page, for now with nothing but the line.
    expect(entry, findsOneWidget);
    expect(find.text('6,6 km'), findsOneWidget);
    expect(services.settings.sport, Sport.hiking);
    expect(find.textContaining('nur die Linie bekannt'), findsOneWidget);
    expect(find.textContaining('Schwierigkeit ist unbekannt'), findsOneWidget);
    expect(tester.takeException(), isNull);

    busy = false;
    await tap(find.text('Nochmal'));
    expect(find.textContaining('nur die Linie bekannt'), findsNothing);
    expect(find.textContaining('Schwierigkeit T4'), findsOneWidget);

    await tap(find.text('Andere Richtung'));
    expect(find.text('Navigation starten'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tap(find.text('Speichern'));
    final saved = services.library.routes.single;
    expect(saved.given, isTrue);
    expect(saved.name, 'Kramerplateauweg');
    expect(saved.facts!.id, 3161492);

    // Closed, the page is back at start and destination.
    await tap(find.byTooltip('Tour schließen'));
    expect(find.text('Ziel wählen'), findsOneWidget);
    expect(find.text('Fertige Tour suchen'), findsOneWidget);

    await tester.tap(find.byTooltip('Gespeicherte Routen'));
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('Andere Richtung'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // A saved tour still has its page, now with all details.
    await tap(find.byTooltip('Mehr zur Tour'));
    expect(find.text('T4'), findsOneWidget);
    expect(find.text('Tour planen'), findsNothing);
    final more = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Untergrund'),
      100,
      scrollable: more,
    );
    expect(find.byType(WayBar), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Infos und Bilder'),
      100,
      scrollable: more,
    );
    expect(find.textContaining('Schwierigkeit T4'), findsOneWidget);
    await tap(find.text('Infos und Bilder'));
    expect(find.text('Der Weg führt am Kramer entlang.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await goBack(tester);
    await tester.pumpAndSettle();
    await goBack(tester);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Navigation starten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Navigation starten'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(services.navigation.route!.given, isTrue);
    expect(services.recorder.active, isTrue);
    expect(tester.takeException(), isNull);
    unawaited(services.navigation.stop());
    unawaited(services.recorder.stop());
    await tester.pump(const Duration(seconds: 1));
    services.live.pause();
    await tester.pumpWidget(const SizedBox());
  });
}
