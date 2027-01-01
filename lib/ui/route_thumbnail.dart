import 'dart:math';

import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'ride_map.dart';

/// The shape of a tour as a small picture.
class RouteThumbnail extends StatelessWidget {
  const RouteThumbnail(
    this.points, {
    super.key,
    required this.fallback,
    this.size = 64,
    this.marked,
  });
  final List<LatLng> points;

  /// Shown for a tour without a way.
  final IconData fallback;
  final double size;

  /// Where the user is on the way.
  final LatLng? marked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.surfaceContainerHighest, scheme.surfaceContainer],
          ),
          borderRadius: BorderRadius.circular(size / 4),
        ),
        child: points.length < 2
            ? Icon(fallback, color: scheme.onSurfaceVariant)
            : CustomPaint(painter: _ShapePainter(points, marked: marked)),
      ),
    );
  }
}

/// The shape of a tour in one colour, which draws itself once.
class RouteShape extends StatelessWidget {
  const RouteShape(this.points, {super.key, required this.color});
  final List<LatLng> points;
  final Color color;

  @override
  Widget build(BuildContext context) => points.length < 2
      ? const SizedBox.shrink()
      : RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: motion(context, 1600),
            curve: Curves.easeInOutCubic,
            builder: (_, drawn, _) => CustomPaint(
              size: Size.infinite,
              painter: _ShapePainter(points, color: color, drawn: drawn),
            ),
          ),
        );
}

class _ShapePainter extends CustomPainter {
  _ShapePainter(this.points, {this.color, this.drawn = 1, this.marked});
  final List<LatLng> points;

  /// Null for the colours of the map, with start and end.
  final Color? color;
  final double drawn;
  final LatLng? marked;

  @override
  void paint(Canvas canvas, Size size) {
    // Degrees of longitude get narrower towards the poles.
    final narrow = cos(points.first.latitude * pi / 180);
    final xs = [for (final p in points) p.longitude * narrow];
    final ys = [for (final p in points) -p.latitude];
    final left = xs.reduce(min);
    final top = ys.reduce(min);
    final width = xs.reduce(max) - left;
    final height = ys.reduce(max) - top;
    const margin = 11.0;
    final room = size.shortestSide - 2 * margin;
    final scale = room / max(max(width, height), 1e-6);
    Offset place(double x, double y) => Offset(
      (x - left) * scale + (size.width - width * scale) / 2,
      (y - top) * scale + (size.height - height * scale) / 2,
    );
    Offset at(int i) => place(xs[i], ys[i]);
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    final color = this.color;
    final paint = Paint()
      ..color = color ?? trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = color == null ? 2.5 : 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (drawn < 1) {
      for (final part in path.computeMetrics()) {
        canvas.drawPath(part.extractPath(0, part.length * drawn), paint);
      }
    } else {
      canvas.drawPath(path, paint);
    }
    if (color != null) return;
    canvas
      ..drawCircle(at(0), 3.5, Paint()..color = startColor)
      ..drawCircle(
        at(points.length - 1),
        3.5,
        Paint()..color = destinationColor,
      );
    if (marked case final marked?) {
      final here = place(marked.longitude * narrow, -marked.latitude);
      canvas
        ..drawCircle(here, 6, Paint()..color = Colors.white)
        ..drawCircle(here, 4.5, Paint()..color = routeColor);
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      !identical(old.points, points) ||
      old.drawn != drawn ||
      old.marked != marked ||
      old.color != color;
}
