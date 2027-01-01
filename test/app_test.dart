import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel, StandardMessageCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openfitbike/app.dart';
import 'package:openfitbike/controllers/user_settings.dart';
import 'package:openfitbike/data/memory_store.dart';
import 'package:openfitbike/logic/stats.dart';
import 'package:openfitbike/models.dart';
import 'package:openfitbike/services.dart';
import 'package:openfitbike/services/health_source.dart';
import 'package:openfitbike/ui/analysis_screen.dart';
import 'package:openfitbike/ui/classic_map.dart';
import 'package:openfitbike/ui/focus_screen.dart';
import 'package:openfitbike/ui/running_bar.dart';
import 'package:openfitbike/ui/settings_screen.dart';
import 'package:openfitbike/ui/tour_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('starts, records and shows the saved tour', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
    // The map keeps its tile cache in this folder.
    final cache = Directory.systemTemp.createTempSync('openfitbike');
    addTearDown(() {
      try {
        cache.deleteSync(recursive: true);
      } on FileSystemException {
        // On Windows the cache still holds its file open.
      }
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    // The size of a usual phone.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final location = FakeLocation();
    final sensor = FakeSensor();
    final services = AppServices(
      store: MemoryStore(),
      health: FakeHealth()..state = HealthAccess.notGranted,
      sensor: sensor,
      location: location,
    );
    // There is no map engine in tests.
    services.settings.map = MapKind.classic;
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pump();
    expect(find.text('Zugriff erlauben'), findsOneWidget);

    sensor.controller.add(heart(0, 123).copyAt(DateTime.now()));
    await tester.pump();
    await tester.pump();
    expect(find.text('123'), findsOneWidget);
    // The card opens the page of the heart rate.
    await tester.tap(find.text('123'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('24 h'), findsOneWidget);
    await goBack(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // A swipe opens the next page, but a finger on the map moves the map.
    await tester.fling(
      find.text('Zugriff erlauben'),
      const Offset(-250, 0),
      900,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Wandern').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(ClassicMap), const Offset(-250, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Wandern').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Wandern'));
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump();
    expect(services.recorder.active, isTrue);
    // The focus screen opens by itself.
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FocusScreen), findsOneWidget);
    expect(find.text('Suche GPS …'), findsOneWidget);
    final start = services.recorder.tour!.start;
    Future<void> walk(int second) async {
      location.controller.add(
        north(
          0,
          second * 5.0,
          elevation: 40 + second / 2,
          speed: 5,
        ).copyAt(start.add(Duration(seconds: second))),
      );
      await tester.pump();
      await tester.pump();
    }

    for (var s = 0; s <= 20; s++) {
      await walk(s);
    }
    expect(find.text('Suche GPS …'), findsNothing);
    expect(find.text('100 m'), findsWidgets);
    expect(find.textContaining(RegExp(r'^Höhe \d+ m$')), findsOneWidget);
    expect(find.text('123'), findsWidgets);

    await tester.tap(find.text('Pause'));
    await tester.pump();
    expect(find.textContaining('Pause seit'), findsOneWidget);
    expect(services.recorder.paused, isTrue);
    // Back on the tabs, a bar leads to the tour.
    await goBack(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FocusScreen), findsNothing);
    await tester.tap(find.byType(RunningBar));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Weiter'));
    await tester.pump();
    expect(services.recorder.paused, isFalse);

    await tester.tap(find.text('Beenden'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Speichern'));
    // Cancelling a stream completes outside the test's fake clock.
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      await tester.runAsync(pumpEventQueue);
    }
    await tester.pumpAndSettle();
    expect(find.byType(TourScreen), findsOneWidget);
    expect(find.byType(FocusScreen), findsNothing);
    expect(find.widgetWithText(AppBar, 'Auswertung'), findsOneWidget);
    expect(find.text('Pausen'), findsOneWidget);
    expect(services.library.tours.length, 1);
    // Without Health Connect there is nothing to load.
    expect(find.text('Gesundheitsdaten nachladen'), findsNothing);

    await goBack(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Planen'));
    await tester.pump();
    await tester.pump();
    // The sport chosen for recording also counts for planning.
    expect(find.text('Wanderwege zuerst'), findsOneWidget);
    await tester.tap(find.text('Touren'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Wanderung'), findsOneWidget);
    expect(tester.takeException(), isNull);

    services.live.pause();
  });

  testWidgets('evaluates tours and asks for the maximum heart rate', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('openfitbike');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => cache.path,
    );
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final store = MemoryStore();
    for (final (id, sport) in [('a', Sport.cycling), ('b', Sport.hiking)]) {
      final health = [
        for (var s = 0; s <= 1200; s += 10)
          HealthSample(
            kind: HealthKind.heartRate,
            time: start.add(Duration(seconds: s)),
            value: sport == Sport.cycling ? 150 : 100,
          ),
      ];
      final tour = Tour(
        id: id,
        name: id,
        sport: sport,
        start: start,
        end: start.add(const Duration(minutes: 20)),
      );
      await store.insert(
        TourData(summarize(tour, const [], health), const [], health),
      );
    }
    final services = AppServices(
      store: store,
      health: FakeHealth()
        ..samples = [
          for (var d = 0; d < 40; d++)
            HealthSample(
              kind: HealthKind.restingHeartRate,
              time: DateTime(now.year, now.month, now.day - d),
              value: d < 7 ? 55 : 59,
            ),
        ],
      sensor: FakeSensor(),
      location: FakeLocation(),
    );
    // There is no map engine in tests.
    services.settings.map = MapKind.classic;
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pump();
    await tester.tap(find.text('Auswertung'));
    await tester.pumpAndSettle();
    expect(find.text('Ø Puls'), findsOneWidget);
    expect(find.text('125 bpm'), findsOneWidget);

    /// Scrolls the list on [screen] until [target] is there.
    Future<void> reveal(Type screen, Finder target, [double by = 150]) async {
      await tester.scrollUntilVisible(
        target,
        by,
        scrollable: find
            .descendant(
              of: find.byType(screen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }

    await reveal(AnalysisScreen, find.text('Angeben'));
    await tester.tap(find.text('Angeben'));
    await tester.pumpAndSettle();
    Future<void> enter(String label, String text) async {
      final field = find.widgetWithText(TextField, label);
      await reveal(SettingsScreen, field);
      await tester.enterText(field, text);
      await tester.pumpAndSettle();
    }

    await enter('Gewicht heute', '80,5');
    await tester.tap(find.text('Eintragen'));
    await tester.pumpAndSettle();
    expect(services.settings.weight, 80.5);
    await enter('Größe', '180');
    await reveal(SettingsScreen, find.text('BMI 24,8'), -150);
    await enter('Gemessener Maximalpuls', '20');
    expect(find.textContaining('100 bis 230'), findsOneWidget);
    expect(services.settings.maxHeartRate, isNull);
    await enter('Gemessener Maximalpuls', '190');
    await enter('Geburtsjahr', '${now.year - 40}');
    await goBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Maximalpuls 190'), findsOneWidget);
    // Both tours together: 20 min at 150 and 20 min at 100 bpm.
    expect(find.textContaining(RegExp(r'^≈ 3\d0 kcal$')), findsOneWidget);
    // 150 is 79 % and 100 is 53 % of 190.
    expect(find.text('20 min\n50 %'), findsNWidgets(2));

    // Only the bike tour is left.
    await tester.drag(find.byType(ListView).last, const Offset(0, 900));
    await tester.pumpAndSettle();
    final cycling = find.widgetWithText(ChoiceChip, 'Radfahren');
    await tester.ensureVisible(cycling);
    await tester.pumpAndSettle();
    await tester.tap(cycling);
    await tester.pumpAndSettle();
    await reveal(AnalysisScreen, find.text('150 bpm'));
    await reveal(AnalysisScreen, find.text('20 min\n100 %'));

    // The history of a health value is behind its tile.
    await tester.tap(find.text('Live'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ruhepuls'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ruhepuls'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Letzte 7 Tage im Schnitt 55 bpm, in den 4 Wochen davor 59 bpm',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Niedriger als bei dir üblich'), findsOneWidget);
    await tester.tap(find.text('7 Tage'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Was ist üblich?'));
    expect(tester.takeException(), isNull);
    services.live.pause();
  });

  testWidgets('switches to dark mode and keeps it', (tester) async {
    final services = AppServices(
      store: MemoryStore(),
      health: FakeHealth(),
      sensor: FakeSensor(),
      location: FakeLocation(),
    );
    // There is no map engine in tests.
    services.settings.map = MapKind.classic;
    await tester.pumpWidget(OpenHikeAndBikeApp(services: services));
    await tester.pumpAndSettle();
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(Scaffold).last)).brightness;
    expect(brightness(), Brightness.light);
    await tester.tap(find.byTooltip('Einstellungen und Körperdaten').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dunkel'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);

    final next = UserSettings();
    await next.load();
    expect(next.appearance, Appearance.dark);
    await tester.tap(find.text('Wie Handy').first);
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
    services.live.pause();
  });
}
