import 'package:flutter/widgets.dart';

import 'controllers/background_controller.dart';
import 'controllers/health_history.dart';
import 'controllers/indoor_ride.dart';
import 'controllers/live_controller.dart';
import 'controllers/navigation_controller.dart';
import 'controllers/recorder.dart';
import 'controllers/sleep_controller.dart';
import 'controllers/tour_library.dart';
import 'controllers/user_settings.dart';
import 'data/sqlite_store.dart';
import 'data/tour_store.dart';
import 'demo/demo_services.dart';
import 'logic/given_tour.dart';
import 'logic/indoor_route.dart';
import 'models.dart';
import 'services/health_source.dart';
import 'services/heart_rate_sensor.dart';
import 'services/location_source.dart';
import 'services/phone_system.dart';
import 'services/routing.dart';
import 'services/step_source.dart';
import 'services/style_store.dart';
import 'services/tour_finder.dart';
import 'services/tour_guide.dart';
import 'services/trainer.dart';

/// Everything the screens work with.
class AppServices {
  AppServices({
    required TourStore store,
    required this.health,
    required this.sensor,
    required this.location,
    StepSource steps = const NoSteps(),
    this.phone = const NoSystem(),
    Trainer? trainer,
    RoutingService? routing,
    TourFinder? finder,
    TourGuide? guide,
  }) : routing = routing ?? RoutingService(),
       finder = finder ?? TourFinder(),
       guide = guide ?? TourGuide() {
    live = LiveController(health, sensor);
    library = TourLibrary(store, health);
    history = HealthHistory(health);
    sleep = SleepController(health);
    recorder = Recorder(store, library, location, sensor, steps);
    navigation = NavigationController(location, this.routing);
    indoor = IndoorRide(trainer ?? FtmsTrainer(), recorder);
    background = BackgroundController(
      phone,
      sensor,
      recorder,
      navigation,
      settings,
      indoor,
    );
  }

  final HealthSource health;
  final HeartRateSensor sensor;
  final LocationSource location;
  final RoutingService routing;
  final TourFinder finder;
  final TourGuide guide;
  final PhoneSystem phone;
  late final LiveController live;
  late final TourLibrary library;
  late final HealthHistory history;
  late final SleepController sleep;
  final settings = UserSettings();
  final styles = StyleStore();
  late final Recorder recorder;
  late final NavigationController navigation;
  late final IndoorRide indoor;
  late final BackgroundController background;

  /// Starts a tour, along the route while one is followed. With another [sport]
  /// than that of the route it is a tour of its own. Returns null when it runs,
  /// otherwise what is wrong.
  Future<String?> startTour([Sport? sport]) {
    final route = navigation.route;
    final chosen = sport ?? route?.sport ?? settings.sport;
    return recorder.start(
      sport: chosen,
      bike: settings.bike,
      name: route?.sport == chosen ? route?.tourName : null,
    );
  }

  /// Starts a ride on the smart trainer, or without one to try it. Returns null
  /// when it runs, otherwise what is wrong.
  Future<String?> startIndoor(IndoorRoute route, {bool isTrial = false}) =>
      indoor.start(
        route,
        weight: settings.weight,
        threshold: settings.thresholdPower ?? UserSettings.usualThreshold,
        isTrial: isTrial,
      );

  /// A tour the user wants to do again. The planning page takes it.
  final again = ValueNotifier<GivenTour?>(null);

  static Future<AppServices> real() async {
    final services = AppServices(
      store: await SqliteStore.open(),
      health: HealthConnectSource(),
      sensor: BluetoothHeartRateSensor(),
      location: GpsLocationSource(),
      steps: PhoneStepSource(),
      phone: AndroidSystem(),
    );
    // Before the first frame, or a dark app would start with a light flash.
    await services.settings.load();
    return services;
  }

  static Future<AppServices> demo() async {
    final location = DemoLocation();
    final services = AppServices(
      store: await demoStore(),
      health: DemoHealth(),
      sensor: DemoSensor(),
      location: location,
      steps: DemoSteps(),
      trainer: DemoTrainer(),
    );
    final navigation = services.navigation;
    navigation.addListener(
      () => location.path = navigation.route?.points ?? demoLoop,
    );
    services.settings.addListener(
      () => location.sport = services.settings.sport,
    );
    await services.settings.load();
    return services;
  }
}

/// Hands the services down the widget tree.
class Services extends InheritedWidget {
  const Services({super.key, required this.services, required super.child});
  final AppServices services;

  static AppServices of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Services>()!.services;

  @override
  bool updateShouldNotify(Services oldWidget) => false;
}
