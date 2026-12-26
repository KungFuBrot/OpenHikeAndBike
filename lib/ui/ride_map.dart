import 'dart:math';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/user_settings.dart';
import '../language.dart';
import '../models.dart';
import '../services.dart';
import 'classic_map.dart';
import 'vector_map.dart';

const routeColor = Color(0xFF257DE0);
const trackColor = Color(0xFFF47230);
const startColor = Color(0xFF008A17);
const destinationColor = Color(0xFFC62828);

/// Differs from all colours a route can have.
const markedColor = Color(0xFF1B1F1E);

/// What the screens ask of a map, no matter which one is shown. Zoom levels
/// are those of OpenStreetMap.
abstract class MapDriver {
  double get zoom;
  void move(LatLng position, double zoom);

  /// Like [move], but softly when the place is near.
  void glide(LatLng position, double zoom);

  /// Moves softly, with [bearing] at the top.
  void follow(LatLng position, double zoom, double bearing);
  void fit(List<LatLng> points, EdgeInsets padding);
}

/// Lets a screen move its map. Does nothing until the map is ready.
class RideMapController {
  MapDriver? _driver;

  bool get ready => _driver != null;

  /// Zoom level, or [fallback] while it is below [least].
  double zoomFrom(double least, double fallback) {
    final zoom = _driver?.zoom ?? 0;
    return zoom < least ? fallback : zoom;
  }

  void attach(MapDriver driver) => _driver = driver;

  void detach(MapDriver driver) {
    // The other kind of map may have taken over already.
    if (identical(_driver, driver)) _driver = null;
  }

  void move(LatLng position, double zoom) => _driver?.move(position, zoom);

  void glide(LatLng position, double zoom) => _driver?.glide(position, zoom);

  void follow(LatLng position, double zoom, double bearing) =>
      _driver?.follow(position, zoom, bearing);

  void fit(List<LatLng> points, EdgeInsets padding) =>
      _driver?.fit(points, padding);
}

/// A stretch of a route with its colour. The numbers are indexes into the
/// route's points.
class RoutePart {
  const RoutePart(this.from, this.to, this.color);
  final int from;
  final int to;
  final Color color;

  /// The points of each part within the first [count] points of [route], for
  /// a line that is still being drawn.
  static List<(List<LatLng>, Color)> slice(
    List<RoutePart> parts,
    List<LatLng> route,
    int count,
  ) => [
    for (final p in parts)
      if (p.from + 1 < count)
        (route.sublist(p.from, min(p.to + 1, count)), p.color),
  ];
}

/// The map with an optional planned route, ridden track and markers. The user
/// chooses in the settings which kind of map it is.
class RideMap extends StatelessWidget {
  const RideMap({
    super.key,
    this.controller,
    this.ready = true,
    this.openZoom = 16,
    this.sport = Sport.cycling,
    this.route = const [],
    this.routeParts = const [],
    this.track = const [],
    this.trackEnd = const [],
    this.trackBreaks = const {},
    this.start,
    this.destination,
    this.vias = const [],
    this.position,
    this.heading,
    this.marked,
    this.fit = const [],
    this.guide,
    this.onTap,
    this.onLongPress,
    this.onReady,
    this.onMoved,
    this.drawLines = false,
  });

  final RideMapController? controller;

  /// False while it is still open where the map has to start.
  final bool ready;

  /// Zoom level at first, when the map opens at a single place.
  final double openZoom;

  /// Decides which ways are highlighted.
  final Sport sport;
  final List<LatLng> route;

  /// Colours of the route. Without them it is blue all the way.
  final List<RoutePart> routeParts;
  final List<LatLng> track;

  /// The newest part of the way during a tour. Apart from [track], so that
  /// only this short part is drawn anew every second.
  final List<LatLng> trackEnd;

  /// Points of [track] after which there was a pause. No line leads over it.
  final Set<int> trackBreaks;
  final LatLng? start;
  final LatLng? destination;

  /// Places in between, shown with their number.
  final List<LatLng> vias;
  final LatLng? position;
  final double? heading;

  /// A place the user points at elsewhere, like in the elevation profile.
  final LatLng? marked;

  /// Points that are visible at first.
  final List<LatLng> fit;

  /// Opens the map the way [RideMapController.follow] shows it, for
  /// navigation. An overview first would only make the camera jump.
  final ({LatLng position, double bearing})? guide;
  final void Function(LatLng)? onTap;
  final void Function(LatLng)? onLongPress;
  final VoidCallback? onReady;

  /// Called when the user moves the map by hand.
  final VoidCallback? onMoved;

  /// Lets a new line grow from its start. Not for the way during a tour, which
  /// changes every second.
  final bool drawLines;

  /// Where the map opens, null for the whole country.
  LatLng? get openAt => guide?.position ?? fit.firstOrNull ?? position;

  static const germany = LatLng(51.2, 10.4);

  /// Zoom level for navigation.
  static const guideZoom = 17.0;

  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return MapCover(
        text: tr('Suche deinen Standort …', 'Looking for your location …'),
      );
    }
    final settings = Services.of(context).settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (_, _) => switch (settings.map) {
        MapKind.vector => VectorMap(this),
        MapKind.classic => ClassicMap(this),
      },
    );
  }
}

/// A quiet surface in place of a map that is not ready to be seen.
class MapCover extends StatelessWidget {
  const MapCover({super.key, this.text});

  /// Shown when it takes longer.
  final String? text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainer,
      child: SizedBox.expand(
        child: text == null
            ? null
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 1000),
                curve: const Interval(0.6, 1),
                builder: (_, v, child) => Opacity(opacity: v, child: child),
                child: Center(
                  child: Text(
                    text!,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Names the makers of a map, as their licences ask for.
class MapCredit extends StatelessWidget {
  const MapCredit(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomRight,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.7),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(text, style: Theme.of(context).textTheme.labelSmall),
      ),
    ),
  );
}

/// The number of a place in between, on the map and in the list.
class ViaNumber extends StatelessWidget {
  const ViaNumber(this.number, {super.key});
  final int number;

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFF6A3FA0),
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2),
    ),
    child: Text(
      '$number',
      textScaler: TextScaler.noScaling,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}
