import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/chart_data.dart';
import 'motion.dart';

export '../logic/chart_data.dart';

/// Colours per measure, for light and dark surfaces.
abstract final class ChartColors {
  static Color heartRate(BuildContext c) =>
      _pick(c, const Color(0xFFEC4647), const Color(0xFFEB6263));
  static Color speed(BuildContext c) =>
      _pick(c, const Color(0xFF257DE0), const Color(0xFF338CED));
  static Color elevation(BuildContext c) =>
      _pick(c, const Color(0xFF008A17), const Color(0xFF0AAC23));

  static Color variability(BuildContext c) =>
      _pick(c, const Color(0xFF6A4CE2), const Color(0xFF9887EF));

  static Color power(BuildContext c) =>
      _pick(c, const Color(0xFFF47230), const Color(0xFFE76624));
  static Color weight(BuildContext c) =>
      _pick(c, const Color(0xFF257DE0), const Color(0xFF338CED));

  static Color _pick(BuildContext c, Color light, Color dark) =>
      Theme.of(c).brightness == Brightness.dark ? dark : light;
}

/// One measure over time. Touch and drag to read single values.
class LineChart extends StatefulWidget {
  const LineChart({
    super.key,
    required this.points,
    required this.color,
    required this.formatX,
    required this.formatY,
    required this.label,
    this.maxGap = 90,
    this.minSpanX = 1,
    this.minSpanY = 1,
    this.colorAt,
    this.band,
    this.marker,
    this.isLive = false,
    this.onTouch,
    this.height = 160,
  });

  final List<ChartPoint> points;
  final Color color;
  final String Function(double x) formatX;
  final String Function(double y) formatY;

  /// Describes the chart for screen readers.
  final String label;

  /// Longer pauses between points, in seconds, leave a gap in the line.
  final double maxGap;

  /// The axes cover at least this much. Without it, a chart that has just
  /// started stretches a few points over its whole size, and every new one makes
  /// it jump.
  final double minSpanX;
  final double minSpanY;

  /// Colours the line by the height of its values instead of in [color].
  final Color Function(double y)? colorAt;

  /// The usual range, shown as a stripe behind the line.
  final (double, double)? band;

  /// Marks a place on the line. What lies ahead of it is paler.
  final double? marker;

  /// Marks the newest point, which rings with every new value.
  final bool isLive;

  /// Told which point the finger is at, and null when it is gone.
  final ValueChanged<double?>? onTouch;

  final double height;

  @override
  State<LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<LineChart> with TickerProviderStateMixin {
  double? _touchX;

  /// Draws the line from left to right when the chart appears.
  late final _drawn = AnimationController(vsync: this);
  late final _reveal = CurvedAnimation(
    parent: _drawn,
    curve: Curves.easeInOutCubic,
  );

  /// Lets the marker glide to its new place and ring once. Rests until the next
  /// value.
  late final _move = AnimationController(vsync: this, value: 1);

  /// Where the marker set off, and where it last arrived.
  double? _from;
  double? _arrived;

  _Plot? _plot;
  Object? _plotKey;

  /// Measures and curves are the same for every frame of an animation.
  _Plot _plotFor(Size size, ColorScheme scheme) {
    final key = (
      widget.points,
      size,
      scheme,
      widget.color,
      widget.band,
      widget.formatY(0),
      language,
    );
    if (key != _plotKey) {
      _plot = _Plot(widget, size, scheme);
      _plotKey = key;
    }
    return _plot!;
  }

  /// Where the marker is drawn on its way to [to].
  double _glideTo(double to) {
    final from = _from;
    return from == null
        ? to
        : from + (to - from) * Curves.easeInOut.transform(_move.value);
  }

  double? _touched;

  void _touch(double? touchX) {
    setState(() => _touchX = touchX);
    final x = touchX == null ? null : _plot?.nearest(touchX).x;
    if (x == _touched) return;
    _touched = x;
    widget.onTouch?.call(x);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_drawn.duration != null) return;
    _drawn
      ..duration = motion(context, 1100)
      ..forward();
  }

  @override
  void didUpdateWidget(LineChart old) {
    super.didUpdateWidget(old);
    final (before, now) = (old.marker, widget.marker);
    final moved = before != null && now != null && before != now;
    final grew =
        (widget.isLive || now != null) &&
        old.points.lastOrNull?.x != widget.points.lastOrNull?.x;
    if (!moved && !grew) return;
    // On a long way each step is less than a pixel. An animation for it would
    // only cost battery.
    if (moved && identical(old.points, widget.points)) {
      final plot = _plot;
      final step = now - (_arrived ??= before);
      if (plot != null && plot.widthOf(step).abs() < 2) {
        _from = null;
        return;
      }
      _from = _glideTo(before);
    } else {
      // Another line has other places.
      _from = null;
    }
    _arrived = now;
    _move
      ..duration = motion(context, 900)
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _reveal.dispose();
    _drawn.dispose();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    if (points.length < 2) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final low = points.map((p) => p.y).reduce(min);
    final high = points.map((p) => p.y).reduce(max);
    void touch(Offset position) => _touch(position.dx);
    void release() => _touch(null);
    return Semantics(
      label: tr(
        '${widget.label}, von ${widget.formatY(low)} '
            'bis ${widget.formatY(high)}',
        '${widget.label}, from ${widget.formatY(low)} to '
            '${widget.formatY(high)}',
      ),
      child: GestureDetector(
        onTapDown: (d) => touch(d.localPosition),
        onTapUp: (_) => release(),
        onTapCancel: release,
        onHorizontalDragStart: (d) => touch(d.localPosition),
        onHorizontalDragUpdate: (d) => touch(d.localPosition),
        onHorizontalDragEnd: (_) => release(),
        child: MouseRegion(
          onHover: (e) => touch(e.localPosition),
          onExit: (_) => release(),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(double.infinity, widget.height),
              painter: _LinePainter(
                chart: widget,
                scheme: scheme,
                plotFor: (size) => _plotFor(size, scheme),
                marker: () => switch (widget.marker) {
                  final to? => _glideTo(to),
                  null => null,
                },
                touchX: _touchX,
                reveal: _reveal,
                move: _move,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

TextPainter _text(String text, Color color, {bool bold = false}) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(
      color: color,
      fontSize: bold ? 12 : 11,
      fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  ),
  textDirection: TextDirection.ltr,
)..layout();

/// The measures of a chart, its curve and its scales, for one size.
class _Plot {
  _Plot(this.chart, Size size, ColorScheme scheme) {
    final points = chart.points;
    x1 = points.last.x;
    x0 = min(points.first.x, x1 - chart.minSpanX);
    var low = points.map((p) => p.y).reduce(min);
    var high = points.map((p) => p.y).reduce(max);
    if (chart.band case (final from, final to)?) {
      low = min(low, from);
      high = max(high, to);
    }
    final missing = chart.minSpanY - (high - low);
    if (missing > 0) {
      low -= missing / 2;
      high += missing / 2;
    }
    final step = _niceStep((high - low) / 3);
    y0 = (low / step).floor() * step;
    y1 = max((high / step).ceil() * step, y0 + step);

    final faint = scheme.onSurfaceVariant;
    final scale = [
      for (var y = y0; y <= y1 + step / 2; y += step)
        (y, _text('${y.round()}', faint)),
    ];
    final left = scale.map((s) => s.$2.width).reduce(max) + 10;
    area = Rect.fromLTRB(left, 10, size.width - 10, size.height - 20);
    lines = [for (final (y, _) in scale) py(y)];
    labels = [
      for (final (y, text) in scale)
        (text, Offset(left - 10 - text.width, py(y) - text.height / 2)),
      ..._timeLabels(faint, size),
    ];

    var from = 0;
    for (var i = 1; i <= points.length; i++) {
      if (i < points.length && points[i].x - points[i - 1].x <= chart.maxGap) {
        continue;
      }
      _add(
        SmoothLine(
          from == 0 && i == points.length ? points : points.sublist(from, i),
        ),
      );
      from = i;
    }
    // From the top of the chart to its bottom.
    shades = [
      for (var i = 0; i <= 12; i++)
        chart.colorAt?.call(y1 - (y1 - y0) * i / 12) ?? chart.color,
    ];
  }

  final LineChart chart;
  late final double x0, x1, y0, y1;

  /// Where the curve is.
  late final Rect area;

  /// Heights of the lines behind the curve.
  late final List<double> lines;
  late final List<(TextPainter, Offset)> labels;
  late final List<Color> shades;
  final curve = Path();
  final fill = Path();

  /// The curve between the gaps.
  final stretches = <SmoothLine>[];

  /// The pixels of a step along x.
  double widthOf(double step) => step / (x1 - x0) * area.width;
  double px(double x) => area.left + (x - x0) / (x1 - x0) * area.width;

  /// The point nearest to a place on the display.
  ChartPoint nearest(double px) {
    final x = x0 + (px - area.left) / area.width * (x1 - x0);
    return chart.points.reduce(
      (a, b) => (a.x - x).abs() <= (b.x - x).abs() ? a : b,
    );
  }

  double py(double y) => area.bottom - (y - y0) / (y1 - y0) * area.height;

  /// The first and the last value of x, and one in the middle where there is
  /// room.
  Iterable<(TextPainter, Offset)> _timeLabels(Color ink, Size size) sync* {
    final top = area.bottom + 6;
    final first = _text(chart.formatX(x0), ink);
    final last = _text(chart.formatX(x1), ink);
    yield (first, Offset(area.left, top));
    yield (last, Offset(area.right - last.width, top));
    final middle = _text(chart.formatX((x0 + x1) / 2), ink);
    final at = area.center.dx - middle.width / 2;
    if (at > area.left + first.width + 16 &&
        at + middle.width < area.right - last.width - 16) {
      yield (middle, Offset(at, top));
    }
  }

  void _add(SmoothLine line) {
    stretches.add(line);
    final points = line.points;
    final start = Offset(px(points.first.x), py(points.first.y));
    curve.moveTo(start.dx, start.dy);
    fill
      ..moveTo(start.dx, area.bottom)
      ..lineTo(start.dx, start.dy);
    for (var i = 1; i < points.length; i++) {
      final (a, b) = (points[i - 1], points[i]);
      final third = (b.x - a.x) / 3;
      final (x1, y1) = (px(a.x + third), py(a.y + line.slopes[i - 1] * third));
      final (x2, y2) = (px(b.x - third), py(b.y - line.slopes[i] * third));
      curve.cubicTo(x1, y1, x2, y2, px(b.x), py(b.y));
      fill.cubicTo(x1, y1, x2, y2, px(b.x), py(b.y));
    }
    fill
      ..lineTo(px(points.last.x), area.bottom)
      ..close();
  }

  /// The place on the curve at [x], null in a gap.
  Offset? at(double x) {
    for (final line in stretches) {
      if (x >= line.points.first.x && x <= line.points.last.x) {
        return Offset(px(x), py(line.at(x)));
      }
    }
    return null;
  }

  Color colorAt(double y) => chart.colorAt?.call(y) ?? chart.color;

  static double _niceStep(double raw) {
    final magnitude = pow(10, (log(raw) / ln10).floor()).toDouble();
    for (final f in [1, 2, 5, 10]) {
      if (raw <= f * magnitude) return max(1, f * magnitude);
    }
    return 10 * magnitude;
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.chart,
    required this.scheme,
    required this.plotFor,
    required this.marker,
    required this.touchX,
    required this.reveal,
    required this.move,
  }) : super(repaint: Listenable.merge([reveal, move]));

  final LineChart chart;
  final ColorScheme scheme;
  final _Plot Function(Size) plotFor;
  final double? Function() marker;
  final double? touchX;
  final Animation<double> reveal;
  final Animation<double> move;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = plotFor(size);
    final area = plot.area;
    if (chart.band case (final from, final to)?) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          area.left,
          plot.py(to),
          area.right,
          plot.py(from),
          const Radius.circular(8),
        ),
        Paint()..color = chart.color.withValues(alpha: 0.12),
      );
    }
    final grid = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (final y in plot.lines) {
      canvas.drawLine(Offset(area.left, y), Offset(area.right, y), grid);
    }
    for (final (text, at) in plot.labels) {
      text.paint(canvas, at);
    }

    final drawn = area.left + (size.width - area.left) * reveal.value;
    final marked = marker()?.clamp(plot.x0, plot.x1).toDouble();
    if (marked != null) {
      final x = plot.px(marked);
      _drawCurve(canvas, size, plot, 0, min(x, drawn), 1);
      if (x < drawn) _drawCurve(canvas, size, plot, x, drawn, 0.4);
    } else {
      _drawCurve(canvas, size, plot, 0, drawn, 1);
    }

    if (reveal.value < 1) {
      // The tip of the line that is being drawn.
      final x =
          plot.x0 + (drawn - area.left) / area.width * (plot.x1 - plot.x0);
      if (plot.at(x) case final tip?) _dot(canvas, plot, tip, 0);
      return;
    }
    if (marked != null) {
      final at =
          plot.at(marked) ??
          Offset(plot.px(marked), plot.py(valueAt(chart.points, marked)));
      canvas.drawLine(
        Offset(at.dx, area.bottom),
        at,
        Paint()
          ..color = scheme.onSurface.withValues(alpha: 0.5)
          ..strokeWidth = 1.5,
      );
      _dot(canvas, plot, at, 1 - move.value, isBig: true);
    } else if (chart.isLive) {
      final last = chart.points.last;
      _dot(
        canvas,
        plot,
        Offset(plot.px(last.x), plot.py(last.y)),
        1 - move.value,
      );
    }
    if (touchX case final x?) _reading(canvas, size, plot, x);
  }

  void _drawCurve(
    Canvas canvas,
    Size size,
    _Plot plot,
    double from,
    double to,
    double strength,
  ) {
    Shader shader(double Function(int i) alpha) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (final (i, c) in plot.shades.indexed)
          c.withValues(alpha: strength * alpha(i)),
      ],
    ).createShader(plot.area);
    Paint stroke(double width, double alpha) => Paint()
      ..shader = shader((_) => alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final last = plot.shades.length - 1;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(from, 0, to, size.height))
      ..drawPath(
        plot.fill,
        Paint()..shader = shader((i) => 0.36 * (1 - i / last)),
      )
      // A soft glow around the line.
      ..drawPath(plot.curve, stroke(8, 0.14))
      ..drawPath(plot.curve, stroke(2.5, 1))
      ..restore();
  }

  /// A place on the line. While [ring] falls to zero, a ring spreads from it.
  void _dot(
    Canvas canvas,
    _Plot plot,
    Offset at,
    double ring, {
    bool isBig = false,
  }) {
    final y =
        plot.y1 -
        (at.dy - plot.area.top) / plot.area.height * (plot.y1 - plot.y0);
    final color = plot.colorAt(y);
    final radius = isBig ? 6.0 : 4.5;
    if (ring > 0) {
      canvas.drawCircle(
        at,
        radius + 14 * (1 - ring),
        Paint()..color = color.withValues(alpha: 0.4 * ring),
      );
    }
    canvas
      ..drawCircle(
        at,
        radius + 4,
        Paint()..color = color.withValues(alpha: 0.2),
      )
      ..drawCircle(at, radius + 2, Paint()..color = scheme.surface)
      ..drawCircle(at, radius, Paint()..color = color);
  }

  /// The value under the finger.
  void _reading(Canvas canvas, Size size, _Plot plot, double touched) {
    final area = plot.area;
    final hit = plot.nearest(touched);
    final at = Offset(plot.px(hit.x), plot.py(hit.y));
    canvas.drawLine(
      Offset(at.dx, area.top),
      Offset(at.dx, area.bottom),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scheme.onSurface.withValues(alpha: 0.7),
            scheme.onSurface.withValues(alpha: 0),
          ],
        ).createShader(area)
        ..strokeWidth = 1.5,
    );
    _dot(canvas, plot, at, 0);
    final value = _text(
      chart.formatY(hit.y),
      scheme.onInverseSurface,
      bold: true,
    );
    final time = _text(
      chart.formatX(hit.x),
      scheme.onInverseSurface.withValues(alpha: 0.75),
    );
    final width = value.width + time.width + 28;
    final left = (at.dx - width / 2)
        .clamp(0.0, max(0.0, size.width - width))
        .toDouble();
    final height = value.height + 10;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, width, height),
        const Radius.circular(12),
      ),
      Paint()..color = scheme.inverseSurface,
    );
    value.paint(canvas, Offset(left + 10, 5));
    time.paint(
      canvas,
      Offset(left + 18 + value.width, (height - time.height) / 2),
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.chart.points != chart.points ||
      old.touchX != touchX ||
      old.chart.color != chart.color ||
      old.scheme != scheme ||
      old.chart.marker != chart.marker ||
      old.chart.band != chart.band;
}

/// The shape of the last values in small, without scales.
class Sparkline extends StatelessWidget {
  const Sparkline(
    this.points, {
    super.key,
    required this.color,
    this.isAmount = false,
  });
  final List<ChartPoint> points;
  final Color color;

  /// Bars instead of a line. Today is not over yet, and a line would fall.
  final bool isAmount;

  @override
  Widget build(BuildContext context) => points.length < 2
      ? const SizedBox.shrink()
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: motion(context, 900),
          curve: Curves.easeInOutCubic,
          builder: (_, drawn, _) => CustomPaint(
            size: Size.infinite,
            painter: _SparkPainter(points, color, isAmount, drawn),
          ),
        );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.points, this.color, this.isAmount, this.drawn);
  final List<ChartPoint> points;
  final Color color;
  final bool isAmount;
  final double drawn;

  @override
  void paint(Canvas canvas, Size size) {
    if (isAmount) return _paintBars(canvas, size);
    final x0 = points.first.x;
    final span = points.last.x - x0;
    final low = points.map((p) => p.y).reduce(min);
    final high = points.map((p) => p.y).reduce(max);
    if (span <= 0) return;
    const margin = 4.0;
    final height = size.height - 2 * margin;
    Offset at(ChartPoint p) => Offset(
      margin + (p.x - x0) / span * (size.width - 2 * margin),
      high == low
          ? size.height / 2
          : margin + (high - p.y) / (high - low) * height,
    );
    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    final line = SmoothLine(points);
    for (var i = 1; i < points.length; i++) {
      final (a, b) = (points[i - 1], points[i]);
      final third = (b.x - a.x) / 3;
      final from = at(
        ChartPoint(a.x + third, a.y + line.slopes[i - 1] * third),
      );
      final to = at(ChartPoint(b.x - third, b.y - line.slopes[i] * third));
      final end = at(b);
      path.cubicTo(from.dx, from.dy, to.dx, to.dy, end.dx, end.dy);
    }
    canvas
      ..save()
      ..clipRect(Rect.fromLTWH(0, 0, size.width * drawn, size.height))
      ..drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            colors: [color.withValues(alpha: 0.25), color],
          ).createShader(Offset.zero & size)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..drawCircle(at(points.last), 3, Paint()..color = color)
      ..restore();
  }

  void _paintBars(Canvas canvas, Size size) {
    final high = points.map((p) => p.y).reduce(max);
    if (high <= 0) return;
    // At the right, where a line would end too.
    const width = 7.0;
    const step = 11.0;
    for (final (i, p) in points.reversed.indexed) {
      final right = size.width - i * step;
      if (right < width) return;
      final height = max(3.0, p.y / high * size.height * drawn);
      canvas.drawRRect(
        RRect.fromLTRBR(
          right - width,
          size.height - height,
          right,
          size.height,
          const Radius.circular(3),
        ),
        Paint()..color = color.withValues(alpha: i == 0 ? 1 : 0.35),
      );
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.drawn != drawn || old.points != points || old.color != color;
}
