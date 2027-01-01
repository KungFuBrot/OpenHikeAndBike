import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../logic/indoor_route.dart';
import '../logic/virtual_bike.dart';
import '../models.dart';
import '../services/trainer.dart';
import 'recorder.dart';

/// What sets the resistance.
enum Resistance { route, power }

/// A ride on the smart trainer: the power moves a virtual bike, and the road
/// sets the resistance. The recorder gets its positions like those of GPS.
class IndoorRide extends ChangeNotifier {
  IndoorRide(this.trainer, this._recorder, [this._now = DateTime.now]);

  final Trainer trainer;
  final Recorder _recorder;
  final DateTime Function() _now;

  static const _tick = Duration(milliseconds: 100);

  /// Numbers that change faster cannot be read.
  static const _showEvery = 0.25;

  /// As long as the user has not entered a weight, in kilograms.
  static const usualWeight = 78.0;

  /// The limits of the target power, in watts.
  static const leastTarget = 40;
  static const mostTarget = 600;

  IndoorRoute? _route;
  VirtualBike _bike = VirtualBike(usualWeight);
  Timer? _timer;
  final _sinceTick = Stopwatch();
  double _sinceShown = 0;
  double _sincePoint = 0;
  double _sinceSent = 0;
  double _time = 0;
  int _threshold = 0;

  /// The resistance the trainer has. Null when it is unknown.
  (Resistance, double)? _sent;
  StreamController<TrackPoint>? _points;

  /// Without a trainer, only to try it.
  bool isTrial = false;
  Resistance mode = Resistance.route;

  /// Added to the gradient, in percent.
  double offset = 0;

  /// Watts the trainer holds in [Resistance.power].
  int target = 0;

  /// Watts of the ride without a trainer.
  int trialPower = 0;

  /// Watts on the pedals, and the same a little smoothed for the display.
  double watts = 0;
  double shownWatts = 0;

  /// The finish of a route was reached. Loops go on.
  bool arrived = false;

  IndoorRoute? get route => _route;
  bool get active => _route != null;

  /// Metres per second.
  double get speed => _isMoving ? _bike.speed : 0;

  /// Metres since the start, over all laps.
  double get position => _bike.position;

  /// The same at this moment, between two steps of the calculation.
  double get positionNow => _isMoving
      ? position + speed * min(_sinceTick.elapsedMicroseconds / 1e6, 0.3)
      : position;

  /// Metres since the start of the lap.
  double get along => switch (_route) {
    final route? when route.isLoop => position % route.length,
    _ => position,
  };
  int get lap => switch (_route) {
    final route? when route.isLoop => position ~/ route.length + 1,
    _ => 1,
  };
  double? get cadence => isTrial ? null : trainer.cadence;
  bool get _isMoving => active && !_recorder.paused && !arrived;

  /// Returns null when the ride runs, otherwise what is wrong. [threshold] is
  /// the threshold power.
  Future<String?> start(
    IndoorRoute route, {
    double? weight,
    required int threshold,
    bool isTrial = false,
  }) async {
    final points = StreamController<TrackPoint>.broadcast();
    final problem = await _recorder.startIndoor(
      route.name,
      points.stream,
      // Nobody has done anything for a ride without a trainer.
      isKept: !isTrial,
    );
    if (problem != null) return problem;
    _points = points;
    _bike = VirtualBike(weight ?? usualWeight);
    _threshold = threshold;
    this.isTrial = isTrial;
    mode = Resistance.route;
    offset = 0;
    trialPower = 180;
    watts = shownWatts = 0;
    arrived = false;
    _sent = null;
    // The first tick sends and records at once.
    _sinceShown = _sincePoint = _sinceSent = 1;
    _time = 0;
    _route = route;
    trainer.addListener(_onTrainer);
    _sinceTick
      ..reset()
      ..start();
    _timer = Timer.periodic(_tick, (_) {
      // After a long time without the processor the ride does not jump ahead.
      final seconds = min(_sinceTick.elapsedMicroseconds / 1e6, 3.0);
      _sinceTick.reset();
      advance(seconds);
    });
    notifyListeners();
    return null;
  }

  void _onTrainer() {
    // After a new connection it knows nothing.
    if (trainer.state != TrainerState.connected) _sent = null;
    notifyListeners();
  }

  /// Rides on for some [seconds].
  @visibleForTesting
  void advance(double seconds) {
    final route = _route;
    if (route == null) return;
    _time += seconds;
    watts = isTrial
        ? trialPower == 0
              ? 0
              : max(
                  0,
                  trialPower + 5 * sin(_time / 0.9) + 3 * sin(_time / 0.37),
                )
        : trainer.watts.toDouble();
    shownWatts += (watts - shownWatts) * min(1, seconds * 2);
    if (_isMoving) {
      _bike.ride(seconds, watts: watts, gradientAt: route.gradientAt);
      if (!route.isLoop && position >= route.length) {
        _bike
          ..position = route.length
          ..speed = 0;
        arrived = true;
      }
    } else {
      _bike.speed = 0;
    }
    _sincePoint += seconds;
    if (_sincePoint >= 1) {
      _sincePoint = 0;
      final place = route.positionAt(position);
      _points?.add(
        TrackPoint(
          time: _now(),
          lat: place.latitude,
          lon: place.longitude,
          elevation: route.hasHeights ? route.heightAt(position) : null,
          speed: speed,
          power: watts,
        ),
      );
    }
    _sinceSent += seconds;
    if (!isTrial && _sinceSent >= 1) _setResistance(route);
    _sinceShown += seconds;
    if (_sinceShown >= _showEvery) {
      _sinceShown = 0;
      notifyListeners();
    }
  }

  void _setResistance(IndoorRoute route) {
    if (trainer.state != TrainerState.connected) return;
    final (kind, value) = !_isMoving
        ? (Resistance.route, 0.0)
        : switch (mode) {
            Resistance.route => (
              mode,
              (route.gradientAt(position) + offset).clamp(
                -maxTrainerGradient,
                maxTrainerGradient,
              ),
            ),
            Resistance.power => (mode, target.toDouble()),
          };
    if (_sent case (final before, final old)
        when before == kind && (value - old).abs() < 0.1) {
      return;
    }
    switch (kind) {
      case Resistance.route:
        trainer.climb(value);
      case Resistance.power:
        trainer.hold(value.round());
    }
    _sent = (kind, value);
    _sinceSent = 0;
  }

  /// Harder (1) or easier (-1) by one step.
  void adjust(int direction) {
    if (isTrial) {
      trialPower = (trialPower + 10 * direction).clamp(0, mostTarget);
    } else if (mode == Resistance.power) {
      target = (target + 5 * direction).clamp(leastTarget, mostTarget);
    } else {
      offset = (offset + 0.5 * direction).clamp(
        -maxTrainerGradient,
        maxTrainerGradient,
      );
    }
    notifyListeners();
  }

  /// Begins at the power the user rides at now, at most at the threshold.
  void choose(Resistance value) {
    if (value == mode) return;
    mode = value;
    // At once, not in a second.
    _sinceSent = 1;
    if (value == Resistance.power) {
      final now = (shownWatts / 5).round() * 5;
      target = (now == 0 ? 120 : now).clamp(60, max(60, _threshold));
    }
    notifyListeners();
  }

  /// Ends the ride and lets the trainer go. The recorder has to be ended
  /// before.
  Future<void> stop() async {
    if (!active) return;
    _timer?.cancel();
    _timer = null;
    _sinceTick.stop();
    _route = null;
    trainer.removeListener(_onTrainer);
    unawaited(_points?.close());
    _points = null;
    notifyListeners();
    if (!isTrial) await trainer.release();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
