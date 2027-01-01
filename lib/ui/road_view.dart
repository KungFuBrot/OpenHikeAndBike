import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/indoor_ride.dart';
import '../language.dart';
import '../logic/indoor_route.dart';

/// The virtual road with the rider, after VeloRoom. It moves for as long as
/// the user rides, and rests in a pause.
class RoadView extends StatefulWidget {
  const RoadView(this.ride, {super.key});
  final IndoorRide ride;

  @override
  State<RoadView> createState() => _RoadViewState();
}

class _RoadViewState extends State<RoadView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _scene = ValueNotifier((position: 0.0, pedal: 0.0));
  Duration _last = Duration.zero;

  /// 30 pictures a second are enough and spare the battery.
  static const _pause = Duration(milliseconds: 30);

  void _onTick(Duration now) {
    final passed = now - _last;
    if (passed < _pause) return;
    _last = now;
    _move(min(passed.inMicroseconds / 1e6, 0.1));
  }

  /// With reduced motion the picture only changes together with the numbers.
  void _onRide() {
    if (!_ticker.isActive) _move(0);
  }

  void _move(double seconds) {
    final ride = widget.ride;
    if (!ride.active) return;
    final turns =
        ride.cadence ??
        (ride.mode == Resistance.power ? 85 : 72 + ride.watts / 16);
    final pedals = ride.watts > 5 && ride.speed > 0;
    _scene.value = (
      position: ride.positionNow,
      pedal:
          (_scene.value.pedal + (pedals ? seconds * turns / 60 * 2 * pi : 0)) %
          (2 * pi),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.ride.addListener(_onRide);
    _scene.value = (position: widget.ride.position, pedal: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final moves = !MediaQuery.disableAnimationsOf(context);
    if (moves && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!moves && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    widget.ride.removeListener(_onRide);
    _ticker.dispose();
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.ride.route;
    return Semantics(
      label: tr('Straße mit Radfahrer', 'Road with a cyclist'),
      child: RepaintBoundary(
        child: route == null
            ? const SizedBox.expand()
            : CustomPaint(
                size: Size.infinite,
                painter: _RoadPainter(route, widget.ride, _scene),
              ),
      ),
    );
  }
}

/// A picture beside the road, in metres.
class _Thing {
  _Thing(this.width, this.height, void Function(Canvas) draw) {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder)..scale(_sharpness));
    final picture = recorder.endRecording();
    image = picture.toImageSync(
      (width * _sharpness).ceil(),
      (height * _sharpness).ceil(),
    );
    picture.dispose();
  }
  final double width;
  final double height;
  late final ui.Image image;

  /// Pixels for each metre.
  static const _sharpness = 40.0;

  static Paint _fill(int color) => Paint()..color = Color(color);

  static void _leaves(
    Canvas c,
    double x,
    double y,
    double rx,
    double ry,
    int color,
  ) => c.drawOval(
    Rect.fromCenter(center: Offset(x, y), width: 2 * rx, height: 2 * ry),
    _fill(color),
  );

  static final poplar = _Thing(3, 13, (c) {
    c.drawRect(const Rect.fromLTWH(1.35, 10.5, .32, 2.5), _fill(0xFF6A5846));
    _leaves(c, 1.5, 6.2, 1.15, 5.9, 0xFF4D7442);
    _leaves(c, 1.2, 5.6, .7, 4.9, 0xFF6A9152);
    _leaves(c, 1.75, 8.6, .8, 2.9, 0xFF456A3C);
  });
  static final tree = _Thing(7, 8, (c) {
    c.drawRect(const Rect.fromLTWH(3.25, 5, .5, 3), _fill(0xFF64503D));
    _leaves(c, 3.5, 3.5, 3.2, 2.9, 0xFF4A703C);
    _leaves(c, 2.4, 3, 1.9, 1.8, 0xFF648B49);
    _leaves(c, 4.7, 2.6, 1.7, 1.6, 0xFF5A8143);
  });
  static final bush = _Thing(3, 1.6, (c) {
    _leaves(c, 1.5, 1, 1.4, .75, 0xFF557B40);
    _leaves(c, 1, .8, .8, .55, 0xFF719650);
  });
  static final house = _Thing(11, 8, (c) {
    c
      ..drawRect(const Rect.fromLTWH(.5, 3.4, 10, 4.6), _fill(0xFFA4543C))
      ..drawPath(
        Path()..addPolygon(const [
          Offset(0, 3.6),
          Offset(1.6, .8),
          Offset(9.4, .8),
          Offset(11, 3.6),
        ], true),
        _fill(0xFF4C4A52),
      )
      ..drawRect(const Rect.fromLTWH(8, 0, .9, 1.8), _fill(0xFF8C4531));
    for (final x in [1.5, 3.7, 8.0]) {
      c
        ..drawRect(Rect.fromLTWH(x, 4.5, 1.3, 1.5), _fill(0xFFF2EFE4))
        ..drawRect(Rect.fromLTWH(x + .15, 4.65, 1, 1.2), _fill(0xFF2F4B5C));
    }
    c.drawRect(const Rect.fromLTWH(6, 5.2, 1.2, 2.8), _fill(0xFF2E5A4A));
  });
  static final milestone = _Thing(.8, 1.15, (c) {
    c
      ..drawCircle(const Offset(.4, .4), .38, _fill(0xFFF2C21A))
      ..drawRect(const Rect.fromLTWH(.02, .4, .76, .1), _fill(0xFFF2C21A))
      ..drawRect(const Rect.fromLTWH(.02, .48, .76, .67), _fill(0xFFF7F8F4))
      ..drawRect(const Rect.fromLTWH(.2, .62, .4, .09), _fill(0xFF1C2A3A))
      ..drawRect(const Rect.fromLTWH(.27, .8, .26, .07), _fill(0xFF1C2A3A));
  });
}

/// The same for the same place, in any browser too.
double _chance(int n, [int kind = 0]) => Random(n * 8191 + kind).nextDouble();

class _RoadPainter extends CustomPainter {
  _RoadPainter(this.route, this.ride, this.scene) : super(repaint: scene);
  final IndoorRoute route;
  final IndoorRide ride;
  final ValueNotifier<({double position, double pedal})> scene;

  /// Metres of a stretch of road, and how many there are to see.
  static const _piece = 5;
  static const _sight = 96;

  /// Hills look flat on a small picture, so they are drawn higher.
  static const _steepness = 1.7;

  static const _haze = Color(0xFFC4D8DE);
  static const _fields = [
    Color(0xFF80A44E),
    Color(0xFFE3C434),
    Color(0xFF6A9246),
    Color(0xFF9EB25C),
    Color(0xFF937558),
    Color(0xFF789C48),
  ];

  final _x = List.filled(_sight + 1, 0.0);
  final _y = List.filled(_sight + 1, 0.0);

  /// Pixels for each metre at that distance.
  final _scale = List.filled(_sight + 1, 0.0);
  final _paint = Paint();

  /// The sky and the far hills, which are the same as long as the size is.
  static (Size, ui.Picture, ui.Picture)? _far;

  @override
  void paint(Canvas canvas, Size size) {
    final (position: z, :pedal) = scene.value;
    final Size(:width, :height) = size;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);

    // The camera follows a little behind and above the rider.
    const behind = 5.5;
    const aside = 1.1;
    final horizon = height * 0.43;
    final focus = height * 0.95;
    final eye = z - behind;
    final eyeHeight = route.heightAt(eye) * _steepness + 2.15;
    final tilt = route.gradientAt(z) / 100 * _steepness * 0.62;

    final (_, sky, hills) = _background(size);
    canvas.drawPicture(sky);
    final skyline = horizon + focus * tilt * 0.55;
    final shift = (route.bearingAt(eye) * focus * 0.6) % (2 * width);
    for (final x in [-shift, 2 * width - shift]) {
      if (x >= width) continue;
      canvas
        ..save()
        ..translate(x, skyline - height * 0.16 + 2)
        ..drawPicture(hills)
        ..restore();
    }
    canvas.drawRect(
      Rect.fromLTRB(0, skyline, width, height),
      _fill(const Color(0xFF80A064), 0.72),
    );

    final first = (eye / _piece).floor();
    var course = 0.0;
    var side = 0.0;
    var before = eye;
    for (var i = 0; i <= _sight; i++) {
      final at = i == 0 ? eye + 0.01 : ((first + i) * _piece).toDouble();
      final far = max(at - eye, 1.1);
      course += route.curveAt(at) * (at - before);
      side += course * (at - before);
      before = at;
      _scale[i] = focus / far;
      _x[i] = width / 2 + (side - aside) * _scale[i];
      _y[i] =
          horizon -
          focus * ((route.heightAt(at) * _steepness - eyeHeight) / far - tilt);
    }
    // From far to near, so that the near covers the far.
    for (var i = _sight - 1; i >= 0; i--) {
      final lap = _piecesInLap;
      final n = lap == null ? first + i : (first + i) % lap;
      final haze = pow(i / _sight, 1.35) * 0.88;
      if (_y[i] > _y[i + 1] && _y[i + 1] < height) {
        _ground(canvas, i, n, haze, width);
      }
      if (i > 1) _things(canvas, i, n, haze, width);
    }
    final road =
        horizon -
        focus * ((route.heightAt(z) * _steepness - eyeHeight) / behind - tilt);
    _rider(canvas, Offset(width / 2, road), focus / behind, z, pedal);
    canvas.restore();
  }

  late final int? _piecesInLap = route.isLoop
      ? (route.length / _piece).round()
      : null;

  Paint _fill(Color color, [num haze = 0]) =>
      _paint..color = Color.lerp(color, _haze, haze.toDouble())!;

  void _ground(Canvas canvas, int i, int n, num haze, double width) {
    final top = _y[i + 1].floorToDouble();
    final bottom = _y[i].ceilToDouble() + 1;
    final field = (n / 22).floor();
    final middle = ((_x[i] + _x[i + 1]) / 2).clamp(0.0, width);
    Color color(int side) => _fields[(_chance(field, side) * 6).floor()];
    canvas
      ..drawRect(Rect.fromLTRB(0, top, middle, bottom), _fill(color(1), haze))
      ..drawRect(
        Rect.fromLTRB(middle, top, width, bottom),
        _fill(color(2), haze),
      );
    _band(
      canvas,
      i,
      -5.2,
      5.2,
      n.isOdd ? const Color(0xFF799E4C) : const Color(0xFF729648),
      haze,
    );
    _band(canvas, i, -3.1, 3.1, const Color(0xFF62676D), haze);
    if (i >= 60) return;
    const white = Color(0xFFECEEE8);
    _band(canvas, i, -2.95, -2.83, white, haze);
    _band(canvas, i, 2.83, 2.95, white, haze);
    if (n % 3 == 0) _band(canvas, i, -0.07, 0.07, white, haze);
  }

  /// A strip of the road from [left] to [right] of its middle, in metres.
  void _band(
    Canvas canvas,
    int i,
    double left,
    double right,
    Color color,
    num haze,
  ) {
    final (near, far) = (_scale[i], _scale[i + 1]);
    canvas.drawPath(
      Path()
        ..moveTo(_x[i] + left * near, _y[i] + 1)
        ..lineTo(_x[i] + right * near, _y[i] + 1)
        ..lineTo(_x[i + 1] + right * far, _y[i + 1] - 1)
        ..lineTo(_x[i + 1] + left * far, _y[i + 1] - 1)
        ..close(),
      _fill(color, haze),
    );
  }

  void _things(Canvas canvas, int i, int n, num haze, double width) {
    void put(_Thing thing, double side) {
      final scale = _scale[i];
      final box = Rect.fromLTWH(
        _x[i] + (side - thing.width / 2) * scale,
        _y[i] - thing.height * scale,
        thing.width * scale,
        thing.height * scale,
      );
      if (box.height < 2 || box.left > width || box.right < 0) return;
      canvas.drawImageRect(
        thing.image,
        Offset.zero &
            Size(thing.image.width.toDouble(), thing.image.height.toDouble()),
        box,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(0, 0, 0, 1 - haze * 0.45),
      );
    }

    if (n % (1000 ~/ _piece) == 0) put(_Thing.milestone, 4);
    final stretch = (n / 60).floor();
    final kind = _chance(stretch, 7);
    if (kind < 0.36) {
      if (n % 4 != 0) return;
      put(_Thing.poplar, -7);
      put(_Thing.poplar, 7);
    } else if (kind < 0.52 && n % 60 == 24) {
      put(_Thing.house, _chance(stretch, 8) < 0.5 ? -13 : 13);
    } else {
      for (final side in [-1, 1]) {
        final chance = _chance(n, side + 11);
        if (chance < 0.05) {
          put(_Thing.tree, side * (9 + _chance(n, 20 + side) * 22));
        } else if (chance < 0.13) {
          put(_Thing.bush, side * (6.5 + _chance(n, 30 + side) * 9));
        }
      }
    }
  }

  void _rider(
    Canvas canvas,
    Offset foot,
    double scale,
    double z,
    double pedal,
  ) {
    final lean =
        (route.curveAt(z) * ride.speed * ride.speed / 9.81 * 1.6).clamp(
          -0.3,
          0.3,
        ) +
        (ride.watts > 5 && ride.speed > 0 ? sin(pedal) * 0.012 : 0);
    canvas
      ..save()
      ..translate(foot.dx, foot.dy)
      ..drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: .68 * scale,
          height: .12 * scale,
        ),
        _fill(const Color(0x33000000)),
      )
      ..rotate(lean)
      // From here on in metres, upwards.
      ..scale(scale, -scale);

    void line(int color, double width, List<double> at) {
      final path = Path()..moveTo(at[0], at[1]);
      for (var i = 2; i < at.length; i += 2) {
        path.lineTo(at[i], at[i + 1]);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    void oval(int color, double y, double rx, double ry) => canvas.drawOval(
      Rect.fromCenter(center: Offset(0, y), width: 2 * rx, height: 2 * ry),
      _fill(Color(color)),
    );

    // Handlebar, wheel and frame.
    line(0xFF22272D, .035, [-.21, .93, .21, .93]);
    line(0xFF1D2228, .05, [0, .03, 0, .66]);
    line(0xFF1C4F7C, .03, [-.05, .34, -.03, .8, .03, .8, .05, .34]);
    for (final side in [-1, 1]) {
      final turn = pedal + (side > 0 ? pi : 0);
      final foot = .3 + .17 * cos(turn);
      final knee = .64 + .1 * cos(turn);
      line(0xFFD5A27F, .085, [side * .12, knee, side * .1, foot + .07]);
      line(0xFF1C2A3A, .13, [side * .09, .92, side * .13, knee + .03]);
      line(0xFFF4F5F1, .075, [side * .1, foot + .1, side * .1, foot + .06]);
      line(0xFF1D2228, .085, [side * .1, foot, side * .1, foot - .015]);
    }
    // Arms, then the jersey.
    for (final side in [-1, 1]) {
      line(0xFFD5A27F, .07, [
        side * .2, 1.27, side * .25, 1.08, side * .2, .95, //
      ]);
    }
    oval(0xFF1C2A3A, .94, .175, .13);
    canvas.drawPath(
      Path()
        ..moveTo(-.16, .96)
        ..cubicTo(-.17, 1.12, -.25, 1.2, -.24, 1.31)
        ..cubicTo(-.2, 1.44, .2, 1.44, .24, 1.31)
        ..cubicTo(.25, 1.2, .17, 1.12, .16, .96)
        ..close(),
      _fill(const Color(0xFFF2C21A)),
    );
    line(0xFF1C2A3A, .022, [-.205, 1.16, .205, 1.16]);
    line(0xFFC79A0E, .014, [-.12, 1.03, -.12, .98, .12, .98, .12, 1.03]);
    // Neck and helmet.
    oval(0xFFD5A27F, 1.44, .06, .07);
    oval(0xFFF7F8F4, 1.54, .105, .12);
    line(0xFF30363D, .018, [-.045, 1.48, -.04, 1.62]);
    line(0xFF30363D, .018, [.045, 1.48, .04, 1.62]);
    canvas.restore();
  }

  static (Size, ui.Picture, ui.Picture) _background(Size size) {
    final known = _far;
    if (known != null && known.$1 == size) return known;
    known?.$2.dispose();
    known?.$3.dispose();
    final Size(:width, :height) = size;
    final sky = ui.PictureRecorder();
    final canvas = Canvas(sky)
      ..drawRect(
        Offset.zero & size,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment(0, 0.2),
            colors: [Color(0xFF5C96BD), Color(0xFFB4D0DA), _haze],
            stops: [0, 0.75, 1],
          ).createShader(Offset.zero & size),
      );
    final white = Paint()..color = const Color(0xB8FFFFFF);
    for (var i = 0; i < 9; i++) {
      final cloud = Path();
      final x = _chance(i, 3) * width;
      final y = (0.06 + _chance(i, 4) * 0.2) * height;
      final wide = (0.08 + _chance(i, 5) * 0.12) * width;
      for (var j = -2; j <= 2; j++) {
        cloud.addOval(
          Rect.fromCenter(
            center: Offset(x + j * wide * 0.2, y),
            width: 2 * wide * (0.17 - 0.03 * j.abs()),
            height: 2 * wide * (0.05 - 0.012 * j.abs()),
          ),
        );
      }
      canvas.drawPath(cloud, white);
    }
    final hills = ui.PictureRecorder();
    final ground = Canvas(hills);
    final high = height * 0.16;
    for (final (layer, (color, top, waves)) in const [
      (Color(0xFFA6BFC9), 0.45, 3),
      (Color(0xFF93B0AE), 0.7, 5),
    ].indexed) {
      final path = Path()..moveTo(0, high);
      // Twice as wide as the picture, and its ends fit together.
      for (var i = 0; i <= 240; i++) {
        final a = i / 240 * 2 * pi;
        path.lineTo(
          i / 240 * 2 * width,
          high *
              (top -
                  0.22 * sin(a * waves + layer) -
                  0.12 * sin(a * (waves * 2 + 1) + 2 * layer) -
                  0.04 * sin(a * 17)),
        );
      }
      ground.drawPath(
        path
          ..lineTo(2 * width, high)
          ..close(),
        Paint()..color = color,
      );
    }
    return _far = (size, sky.endRecording(), hills.endRecording());
  }

  @override
  bool shouldRepaint(_RoadPainter old) => old.route != route;
}

/// Green for flat over yellow and orange to red for steep, blue for downhill.
Color gradientColor(double percent) => switch (percent) {
  < -0.8 => const Color(0xFF7FA9BF),
  < 1.5 => const Color(0xFF7D9F4C),
  < 3 => const Color(0xFFE0B21C),
  < 4.5 => const Color(0xFFDD7D23),
  _ => const Color(0xFFB93A22),
};

/// The heights of a whole route, coloured by how steep it is. The part that is
/// done stands out.
class GradientProfile extends StatelessWidget {
  const GradientProfile(this.route, {super.key, this.along});
  final IndoorRoute route;

  /// Metres of the rider since the start of the lap. Null without one.
  final double? along;

  @override
  Widget build(BuildContext context) => Semantics(
    label: tr('Höhenprofil', 'Elevation profile'),
    value: along == null ? null : '${(along! / route.length * 100).round()} %',
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _ProfilePainter(
          route,
          along == null ? null : along! / route.length,
          Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
  );
}

class _ProfilePainter extends CustomPainter {
  _ProfilePainter(this.route, this.part, this.ink);
  final IndoorRoute route;
  final double? part;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final lowest = route.heights.reduce(min);
    // A flat route must not look like mountains.
    final span = max(route.heights.reduce(max) - lowest, 45);
    final done = (part ?? 1) * width;
    const bar = 2.0;
    final top = part == null ? 0.0 : 10.0;
    for (var x = 0.0; x < width; x += bar) {
      final at = x / width * route.length;
      final y =
          (route.heightAt(at) - lowest) / span * (height - top) * 0.86 +
          height * 0.12;
      canvas.drawRect(
        Rect.fromLTRB(x, height - y, min(x + bar, width), height),
        Paint()
          ..isAntiAlias = false
          ..color = gradientColor(route.gradientAt(at))
              .withValues(alpha: x < done ? 1 : 0.38),
      );
    }
    if (part == null) return;
    final paint = Paint()..color = ink;
    canvas
      ..drawRect(Rect.fromLTWH(done - 1, 0, 2, height), paint)
      ..drawPath(
        Path()..addPolygon([
          Offset(done - 6, 0),
          Offset(done + 6, 0),
          Offset(done, 8),
        ], true),
        paint,
      );
  }

  @override
  bool shouldRepaint(_ProfilePainter old) =>
      old.route != route || old.part != part || old.ink != ink;
}
