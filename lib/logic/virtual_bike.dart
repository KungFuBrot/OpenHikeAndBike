import 'dart:math';

import '../language.dart';

/// A road bike that the power on the trainer moves over a virtual road. The
/// same numbers as in VeloRoom.
class VirtualBike {
  VirtualBike(double weight) : _mass = weight + 9;

  /// Rider and bike, in kilograms.
  final double _mass;

  /// Metres per second.
  double speed = 0;

  /// Metres since the start.
  double position = 0;

  static const _gravity = 9.81;
  static const _drivetrain = 0.97;
  static const _rolling = 0.0045;
  static const _airDensity = 1.2;
  static const _dragArea = 0.34;

  /// 72 km/h. Faster, the rider brakes.
  static const _topSpeed = 20.0;

  /// Longer steps would overshoot.
  static const _longestStep = 0.05;

  /// Rides on for some [seconds]. [gradientAt] gives the gradient in percent.
  void ride(
    double seconds, {
    required double watts,
    required double Function(double position) gradientAt,
  }) {
    for (var left = seconds; left > 1e-9; left -= _longestStep) {
      final dt = min(left, _longestStep);
      final force =
          // Without a least speed the force at a standstill would be endless.
          watts * _drivetrain / max(speed, 1.2) -
          _mass * _gravity * (gradientAt(position) / 100 + _rolling) -
          0.5 * _airDensity * _dragArea * speed * speed;
      speed = (speed + force / _mass * dt).clamp(0, _topSpeed);
      position += speed * dt;
    }
  }
}

/// How hard a power is, as parts of the threshold power, which one can hold for
/// about an hour.
enum PowerZone {
  easy(0.55, 'locker', 'easy', 0xFF7FB2CC),
  endurance(0.75, 'Grundlage', 'endurance', 0xFF86B04F),
  tempo(0.9, 'Tempo', 'tempo', 0xFFF2C21A),
  threshold(1.05, 'Schwelle', 'threshold', 0xFFEE8A2C),
  hard(1.2, 'hart', 'hard', 0xFFE25A3A),
  maximum(double.infinity, 'Vollgas', 'all out', 0xFFD23A6A);

  const PowerZone(this.upTo, this._german, this._english, this.color);
  final double upTo;
  final String _german;
  final String _english;
  final int color;

  String get title => 'Zone ${index + 1}, ${tr(_german, _english)}';

  static PowerZone of(double watts, int threshold) =>
      values.firstWhere((z) => watts / threshold <= z.upTo);
}
