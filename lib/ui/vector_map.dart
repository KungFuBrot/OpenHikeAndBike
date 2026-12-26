import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:maplibre_gl/maplibre_gl.dart' as gl;
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/map_style.dart';
import '../models.dart';
import '../services.dart';
import 'motion.dart';
import 'ride_map.dart';

/// The map drawn on the phone from OpenFreeMap's data: sharp at every size,
/// names stay upright when it turns, and with a real dark style.
class VectorMap extends StatefulWidget {
  const VectorMap(this.map, {super.key});
  final RideMap map;

  @override
  State<VectorMap> createState() => _VectorMapState();
}

class _VectorMapState extends State<VectorMap> implements MapDriver {
  gl.MapLibreMapController? _controller;
  String? _style;
  (bool, Sport, Language)? _styleFor;

  /// The style with the app's own layers is there and can be filled.
  bool _filled = false;
  final _images = <String>{};
  Timer? _drawing;

  /// The map has drawn its first picture. Until then it is covered: it moves
  /// to its place, takes its size and loads its data piece by piece.
  bool _calm = false;
  Timer? _impatient;

  /// MapLibre counts zoom levels from tiles of twice the size.
  static const _zoomOffset = 1.0;

  /// Looks ahead a little while navigating.
  static const _tilt = 40.0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepare();
  }

  @override
  void didUpdateWidget(VectorMap old) {
    super.didUpdateWidget(old);
    if (!identical(old.map.controller, widget.map.controller)) {
      old.map.controller?.detach(this);
      if (_controller != null) widget.map.controller?.attach(this);
    }
    _prepare();
    if (_filled) _update(old.map);
  }

  @override
  void dispose() {
    _drawing?.cancel();
    _refit?.cancel();
    _impatient?.cancel();
    widget.map.controller?.detach(this);
    super.dispose();
  }

  Future<void> _prepare() async {
    final wanted = (
      Theme.of(context).brightness == Brightness.dark,
      widget.map.sport,
      language,
    );
    if (wanted == _styleFor) return;
    _styleFor = wanted;
    final (dark, sport, _) = wanted;
    final base = await Services.of(context).styles.load(dark: dark);
    if (!mounted || wanted != _styleFor) return;
    final style = jsonEncode(
      prepareStyle(
        base,
        dark: dark,
        sport: sport,
        routeColor: _hex(routeColor),
        trackColor: _hex(trackColor),
      ),
    );
    setState(() {
      // A new style starts empty.
      _filled = false;
      _style = style;
    });
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  void _onCreated(gl.MapLibreMapController controller) {
    _controller = controller;
    // With slow internet a map in pieces is better than none.
    _impatient = Timer(const Duration(milliseconds: 2500), _uncover);
    widget.map.controller?.attach(this);
    if (widget.map.guide == null && widget.map.fit.length > 1) {
      fit(widget.map.fit, const EdgeInsets.all(40));
    }
    widget.map.onReady?.call();
  }

  void _onIdle() {
    // The empty map before its style, or an overview that is still to come.
    if (_filled && !(_refit?.isActive ?? false)) _uncover();
  }

  void _uncover() {
    if (_calm || !mounted) return;
    _impatient?.cancel();
    setState(() => _calm = true);
    final map = widget.map;
    if (!map.drawLines) return;
    _setLine(MapSource.route, map.route, parts: map.routeParts, animated: true);
    _setLine(
      MapSource.track,
      map.track,
      breaks: map.trackBreaks,
      animated: true,
    );
  }

  /// Everything the app draws itself goes into the fresh style.
  Future<void> _onStyle() async {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _images.clear();
    await _guard(() async {
      await _addImage('arrow', const Size(14, 14), _paintArrow);
      await _addImage('position', const Size(36, 36), _paintPosition);
      await _addImage(
        'heading',
        const Size(36, 36),
        (c, s) => _paintPosition(c, s, heading: true),
      );
      await _addImage(
        'marked',
        const Size(26, 26),
        (c, s) => _disc(c, s, markedColor, 3),
      );
      await _addImage(
        'start',
        const Size(40, 40),
        (c, s) => _paintIcon(c, s, Icons.trip_origin, startColor),
      );
      await _addImage(
        'destination',
        const Size(40, 40),
        (c, s) => _paintIcon(c, s, Icons.location_on, destinationColor),
      );
    });
    if (!mounted) return;
    _filled = true;
    _update(null);
  }

  /// The map can go away or change its style at any moment. Then the call has
  /// nothing to do any more, and the next style brings everything back.
  Future<void> _guard(Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      if (kDebugMode) debugPrint('map: $e');
    }
  }

  void _set(String source, Map<String, Object?> shapes) {
    if (!_filled) return;
    unawaited(
      _guard(() async => _controller?.setGeoJsonSource(source, shapes.cast())),
    );
  }

  /// Sends what has changed since [old], or everything.
  void _update(RideMap? old) {
    final map = widget.map;
    final newRoute = !identical(old?.route, map.route);
    if (newRoute || !identical(old?.routeParts, map.routeParts)) {
      _setLine(
        MapSource.route,
        map.route,
        parts: map.routeParts,
        // Other colours for the same way need no drawing.
        animated: map.drawLines && newRoute,
      );
    }
    if (!identical(old?.track, map.track)) {
      _setLine(
        MapSource.track,
        map.track,
        breaks: map.trackBreaks,
        animated: map.drawLines,
      );
    }
    if (!identical(old?.trackEnd, map.trackEnd)) {
      _setLine(MapSource.trackEnd, map.trackEnd, animated: false);
    }
    if (old == null ||
        old.start != map.start ||
        old.destination != map.destination ||
        !listEquals(old.vias, map.vias)) {
      unawaited(_setPlaces(map));
    }
    if (old == null ||
        old.position != map.position ||
        old.marked != map.marked ||
        old.heading != map.heading) {
      _set(
        MapSource.position,
        pointShapes([
          if (map.position case final p?)
            (
              lat: p.latitude,
              lon: p.longitude,
              icon: map.heading == null ? 'position' : 'heading',
              anchor: 'center',
              heading: map.heading ?? 0,
            ),
          if (map.marked case final p?)
            (
              lat: p.latitude,
              lon: p.longitude,
              icon: 'marked',
              anchor: 'center',
              heading: 0,
            ),
        ]),
      );
    }
  }

  void _setLine(
    String source,
    List<LatLng> points, {
    required bool animated,
    List<RoutePart> parts = const [],
    Set<int> breaks = const {},
  }) {
    // Nobody would see it grow under the cover. It follows after that.
    if (animated && !_calm) return;
    List<(double, double)> pairs(Iterable<LatLng> points) => [
      for (final p in points) (p.latitude, p.longitude),
    ];
    final all = pairs(points);
    Map<String, Object?> shape(int count) => lineShape(
      all.sublist(0, count),
      breaks: breaks,
      parts: [
        for (final (way, color) in RoutePart.slice(parts, points, count))
          (pairs(way), _hex(color)),
      ],
    );
    if (source == MapSource.route) _drawing?.cancel();
    const steps = 14;
    final duration = motion(context, 800);
    if (!animated || all.length < steps * 2 || duration == Duration.zero) {
      _set(source, shape(all.length));
      return;
    }
    // Grows in a few steps. More would only keep the map busy.
    _drawing?.cancel();
    var step = 0;
    _drawing = Timer.periodic(duration ~/ steps, (timer) {
      step++;
      final part = Curves.easeInOut.transform(step / steps);
      _set(source, shape((all.length * part).ceil()));
      if (step == steps) timer.cancel();
    });
  }

  Future<void> _setPlaces(RideMap map) async {
    for (var i = 1; i <= map.vias.length; i++) {
      await _guard(
        () => _addImage(
          'via$i',
          const Size(28, 28),
          (c, s) => _paintNumber(c, s, i),
        ),
      );
    }
    if (!mounted || !identical(map, widget.map) && map.vias.isNotEmpty) {
      // Newer places are on their way.
      if (!mounted) return;
      map = widget.map;
    }
    _set(
      MapSource.places,
      pointShapes([
        if (map.start case final p?)
          (
            lat: p.latitude,
            lon: p.longitude,
            icon: 'start',
            anchor: 'center',
            heading: 0,
          ),
        for (final (i, p) in map.vias.indexed)
          (
            lat: p.latitude,
            lon: p.longitude,
            icon: 'via${i + 1}',
            anchor: 'center',
            heading: 0,
          ),
        if (map.destination case final p?)
          (
            lat: p.latitude,
            lon: p.longitude,
            icon: 'destination',
            anchor: 'bottom',
            heading: 0,
          ),
      ]),
    );
  }

  Future<void> _addImage(
    String name,
    Size size,
    void Function(Canvas, Size) paint,
  ) async {
    if (!_images.add(name)) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder)..scale(ratio), size);
    final image = await recorder.endRecording().toImage(
      (size.width * ratio).ceil(),
      (size.height * ratio).ceil(),
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await _controller?.addImage(name, png!.buffer.asUint8List(), false, ratio);
  }

  static void _text(Canvas canvas, Size size, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        (size.height - painter.height) / 2,
      ),
    );
  }

  static void _paintIcon(
    Canvas canvas,
    Size size,
    IconData icon,
    Color color,
  ) => _text(
    canvas,
    size,
    String.fromCharCode(icon.codePoint),
    TextStyle(
      fontSize: size.height - 4,
      height: 1,
      fontFamily: icon.fontFamily,
      package: icon.fontPackage,
      color: color,
      shadows: const [Shadow(color: Colors.white, blurRadius: 5)],
    ),
  );

  static void _paintNumber(Canvas canvas, Size size, int number) {
    _disc(canvas, size, const Color(0xFF6A3FA0), 2);
    _text(
      canvas,
      size,
      '$number',
      const TextStyle(
        fontSize: 13,
        color: Colors.white,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  static void _disc(Canvas canvas, Size size, Color color, double edge) {
    final center = size.center(Offset.zero);
    canvas
      ..drawCircle(center, size.width / 2, Paint()..color = Colors.white)
      ..drawCircle(center, size.width / 2 - edge, Paint()..color = color);
  }

  static void _paintPosition(Canvas canvas, Size size, {bool heading = false}) {
    _disc(canvas, size, routeColor, 3);
    if (!heading) return;
    final center = size.center(Offset.zero);
    canvas.drawPath(
      Path()
        ..moveTo(center.dx, center.dy - 9)
        ..lineTo(center.dx + 7, center.dy + 8)
        ..lineTo(center.dx, center.dy + 4)
        ..lineTo(center.dx - 7, center.dy + 8)
        ..close(),
      Paint()..color = Colors.white,
    );
  }

  /// Points to the right, along the line.
  static void _paintArrow(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(size.width * 0.35, size.height * 0.28)
      ..lineTo(size.width * 0.65, size.height * 0.5)
      ..lineTo(size.width * 0.35, size.height * 0.72),
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round,
  );

  @override
  double get zoom => (_controller?.cameraPosition?.zoom ?? 0) + _zoomOffset;

  static gl.LatLng _gl(LatLng p) => gl.LatLng(p.latitude, p.longitude);

  @override
  void move(LatLng position, double zoom) {
    _refit?.cancel();
    _moveTo(position, zoom);
  }

  void _moveTo(LatLng position, double zoom) => unawaited(
    _guard(
      () async => _controller?.moveCamera(
        gl.CameraUpdate.newLatLngZoom(_gl(position), zoom - _zoomOffset),
      ),
    ),
  );

  @override
  void glide(LatLng position, double zoom) {
    final camera = _controller?.cameraPosition;
    // Further away, the land would only rush past.
    final near =
        camera != null &&
        (camera.zoom + _zoomOffset - zoom).abs() < 4 &&
        distanceBetween(
              LatLng(camera.target.latitude, camera.target.longitude),
              position,
            ) <
            3000;
    if (!near) return move(position, zoom);
    _refit?.cancel();
    unawaited(
      _guard(
        () async => _controller?.easeCamera(
          gl.CameraUpdate.newLatLngZoom(_gl(position), zoom - _zoomOffset),
          duration: motion(context, 500),
        ),
      ),
    );
  }

  @override
  void follow(LatLng position, double zoom, double bearing) {
    // An overview that is still to come would throw the camera back.
    _refit?.cancel();
    unawaited(
      _guard(
        // Eases along the ground. An animated flight would zoom out and in
        // again on the way.
        () async => _controller?.easeCamera(
          gl.CameraUpdate.newCameraPosition(_guided(position, zoom, bearing)),
          // Not the whole second until the next position, to save battery.
          duration: motion(context, 500),
        ),
      ),
    );
  }

  static gl.CameraPosition _guided(
    LatLng position,
    double zoom,
    double bearing,
  ) => gl.CameraPosition(
    target: _gl(position),
    zoom: zoom - _zoomOffset,
    bearing: bearing,
    tilt: _tilt,
  );

  Timer? _refit;

  @override
  void fit(List<LatLng> points, EdgeInsets padding) {
    _fit(points, padding);
    // Often the page around the map has just changed, and the map gets its new
    // size a moment later.
    _refit?.cancel();
    _refit = Timer(
      const Duration(milliseconds: 350),
      () => _fit(points, padding),
    );
  }

  void _fit(List<LatLng> points, EdgeInsets padding) {
    if (points.isEmpty) return;
    final south = points.map((p) => p.latitude).reduce(min);
    final north = points.map((p) => p.latitude).reduce(max);
    final west = points.map((p) => p.longitude).reduce(min);
    final east = points.map((p) => p.longitude).reduce(max);
    if (north - south < 0.001 && east - west < 0.001) {
      return _moveTo(LatLng((south + north) / 2, (west + east) / 2), 17);
    }
    unawaited(
      _guard(
        () async => _controller?.moveCamera(
          gl.CameraUpdate.newLatLngBounds(
            gl.LatLngBounds(
              southwest: gl.LatLng(south, west),
              northeast: gl.LatLng(north, east),
            ),
            left: padding.left,
            top: padding.top,
            right: padding.right,
            bottom: padding.bottom,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final map = widget.map;
    final style = _style;
    final first = map.openAt;
    return Stack(
      children: [
        // In a browser the map does not claim its drags. Without this, they
        // would swipe to the next tab.
        if (style != null)
          GestureDetector(
            onHorizontalDragUpdate: kIsWeb ? (_) {} : null,
            child: Listener(
              // A finger that moves on the map: the user looks around.
              onPointerMove: (e) {
                if (e.delta.distance > 1) map.onMoved?.call();
              },
              child: gl.MapLibreMap(
                styleString: style,
                initialCameraPosition: switch (map.guide) {
                  final guide? => _guided(
                    guide.position,
                    RideMap.guideZoom,
                    guide.bearing,
                  ),
                  null => gl.CameraPosition(
                    target: _gl(first ?? RideMap.germany),
                    zoom: (first == null ? 6 : map.openZoom) - _zoomOffset,
                  ),
                },
                onMapCreated: _onCreated,
                onStyleLoadedCallback: _onStyle,
                onMapIdle: _onIdle,
                trackCameraPosition: true,
                tiltGesturesEnabled: false,
                compassEnabled: false,
                attributionEnabled: false,
                minMaxZoomPreference: const gl.MinMaxZoomPreference(3, 19),
                // The app draws with its own layers, not with annotations.
                annotationOrder: const [],
                gestureRecognizers: const {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
                onMapClick: map.onTap == null
                    ? null
                    : (_, p) => map.onTap!(LatLng(p.latitude, p.longitude)),
                onMapLongClick: map.onLongPress == null
                    ? null
                    : (_, p) =>
                          map.onLongPress!(LatLng(p.latitude, p.longitude)),
              ),
            ),
          ),
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _calm ? 0 : 1,
            duration: motion(context, 250),
            child: const MapCover(),
          ),
        ),
        Positioned(right: 0, bottom: 0, child: MapCredit(vectorMapAttribution)),
      ],
    );
  }
}
