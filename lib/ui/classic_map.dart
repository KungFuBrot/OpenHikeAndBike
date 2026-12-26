import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../logic/pauses.dart';
import 'motion.dart';
import 'ride_map.dart';

/// The map made of ready pictures from OpenStreetMap.
class ClassicMap extends StatefulWidget {
  const ClassicMap(this.map, {super.key});
  final RideMap map;

  @override
  State<ClassicMap> createState() => _ClassicMapState();
}

class _ClassicMapState extends State<ClassicMap> implements MapDriver {
  final _controller = MapController();

  @override
  void didUpdateWidget(ClassicMap old) {
    super.didUpdateWidget(old);
    if (!identical(old.map.controller, widget.map.controller)) {
      old.map.controller?.detach(this);
      widget.map.controller?.attach(this);
    }
  }

  @override
  void dispose() {
    widget.map.controller?.detach(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  double get zoom => _controller.camera.zoom;

  @override
  void move(LatLng position, double zoom) => _controller.move(position, zoom);

  @override
  void glide(LatLng position, double zoom) => move(position, zoom);

  @override
  void follow(LatLng position, double zoom, double bearing) =>
      _controller.moveAndRotate(position, zoom, -bearing);

  @override
  void fit(List<LatLng> points, EdgeInsets padding) => _controller.fitCamera(
    CameraFit.coordinates(coordinates: points, padding: padding, maxZoom: 17),
  );

  Marker _pin(LatLng point, IconData icon, Color color) => Marker(
    point: point,
    width: 40,
    height: 40,
    alignment: Alignment.topCenter,
    rotate: true,
    child: Icon(
      icon,
      color: color,
      size: 40,
      shadows: const [Shadow(color: Colors.white, blurRadius: 6)],
    ),
  );

  /// Turns the light map dark: inverts it and rotates the colours back, so
  /// that water stays blue and parks stay green.
  static const _dark = ColorFilter.matrix(<double>[
    0.574, -1.43, -0.144, 0, 255, //
    -0.426, -0.43, -0.144, 0, 255, //
    -0.426, -1.43, 0.856, 0, 255, //
    0, 0, 0, 1, 0, //
  ]);

  @override
  Widget build(BuildContext context) {
    final RideMap(
      :route,
      :routeParts,
      :track,
      :trackEnd,
      :trackBreaks,
      :start,
      :destination,
      :vias,
      :position,
      :marked,
      :fit,
      :guide,
      :openAt,
      :openZoom,
      :onTap,
      :onLongPress,
      :drawLines,
    ) = widget.map;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tiles = TileLayer(
      urlTemplate: tileUrl,
      maxNativeZoom: 19,
      // flutter_map keeps the tiles in its own cache, as OpenStreetMap asks.
      tileProvider: NetworkTileProvider(
        headers: kIsWeb ? null : {'User-Agent': userAgent},
      ),
    );
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: openAt ?? RideMap.germany,
        initialZoom: guide != null
            ? RideMap.guideZoom
            : openAt != null
            ? openZoom
            : 6,
        initialRotation: -(guide?.bearing ?? 0),
        initialCameraFit: guide == null && fit.length > 1
            ? CameraFit.coordinates(
                coordinates: fit,
                padding: const EdgeInsets.all(40),
                maxZoom: 17,
              )
            : null,
        maxZoom: 19,
        backgroundColor: dark
            ? const Color(0xFF1B1F1E)
            : const Color(0xFFE0E0E0),
        onTap: onTap == null ? null : (_, p) => onTap(p),
        onLongPress: onLongPress == null ? null : (_, p) => onLongPress(p),
        onMapReady: () {
          widget.map.controller?.attach(this);
          widget.map.onReady?.call();
        },
        onPositionChanged: (_, byHand) {
          if (byHand) widget.map.onMoved?.call();
        },
      ),
      children: [
        if (dark) ColorFiltered(colorFilter: _dark, child: tiles) else tiles,
        if (route.length > 1)
          _Line(route, routeColor, parts: routeParts, animated: drawLines),
        if (track.length > 1)
          _Line(track, trackColor, breaks: trackBreaks, animated: drawLines),
        if (trackEnd.length > 1) _Line(trackEnd, trackColor, animated: false),
        MarkerLayer(
          markers: [
            if (start case final p?) _pin(p, Icons.trip_origin, startColor),
            for (final (i, p) in vias.indexed)
              Marker(
                point: p,
                width: 28,
                height: 28,
                rotate: true,
                child: ViaNumber(i + 1),
              ),
            if (destination case final p?)
              _pin(p, Icons.location_on, destinationColor),
            if (position case final p?)
              Marker(
                point: p,
                width: 36,
                height: 36,
                child: _PositionDot(heading: widget.map.heading),
              ),
            if (marked case final p?)
              Marker(
                point: p,
                width: 26,
                height: 26,
                child: const _PositionDot(color: markedColor),
              ),
          ],
        ),
        MapCredit(mapAttribution),
      ],
    );
  }
}

/// A line on the map. Keeps its layer while the points stay the same, because
/// flutter_map calculates a new layer from scratch.
class _Line extends StatefulWidget {
  const _Line(
    this.points,
    this.color, {
    this.parts = const [],
    this.breaks = const {},
    required this.animated,
  });
  final List<LatLng> points;
  final Set<int> breaks;
  final Color color;
  final List<RoutePart> parts;
  final bool animated;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> with SingleTickerProviderStateMixin {
  late final _drawn = AnimationController(vsync: this);
  Widget? _layer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_drawn.duration == null) _draw();
  }

  void _draw() {
    _layer = null;
    _drawn.duration = widget.animated ? motion(context, 900) : Duration.zero;
    _drawn.forward(from: 0);
  }

  @override
  void didUpdateWidget(_Line old) {
    super.didUpdateWidget(old);
    if (!identical(old.points, widget.points)) {
      _draw();
    } else if (old.color != widget.color ||
        !identical(old.parts, widget.parts)) {
      _layer = null;
    }
  }

  @override
  void dispose() {
    _drawn.dispose();
    super.dispose();
  }

  PolylineLayer _lineOf(List<LatLng> points) => PolylineLayer(
    polylines: [
      for (final part in splitAfter(points, widget.breaks))
        Polyline(
          points: part,
          color: widget.color,
          strokeWidth: 5,
          borderColor: Colors.white,
          borderStrokeWidth: 2,
        ),
      for (final (part, color) in RoutePart.slice(
        widget.parts,
        widget.points,
        points.length,
      ))
        Polyline(points: part, color: color, strokeWidth: 5),
    ],
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _drawn,
    builder: (_, _) {
      if (_drawn.isCompleted) return _layer ??= _lineOf(widget.points);
      final count =
          (Curves.easeInOut.transform(_drawn.value) * widget.points.length)
              .ceil();
      return count < 2
          ? const SizedBox.shrink()
          : _lineOf(widget.points.sublist(0, count));
    },
  );
}

class _PositionDot extends StatelessWidget {
  const _PositionDot({this.heading, this.color = routeColor});
  final double? heading;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
    ),
    child: heading == null
        ? null
        : Transform.rotate(
            angle: heading! * 3.14159265 / 180,
            child: const Icon(Icons.navigation, color: Colors.white, size: 20),
          ),
  );
}
