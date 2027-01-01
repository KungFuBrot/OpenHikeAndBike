import 'dart:async';

import 'package:flutter/foundation.dart';

import '../language.dart';
import '../models.dart';
import '../services/heart_rate_sensor.dart';
import '../services/phone_system.dart';
import 'indoor_ride.dart';
import 'navigation_controller.dart';
import 'recorder.dart';
import 'user_settings.dart';

/// Keeps the app going without its screen for as long as it has something to
/// do: a tour, navigation, or the live heart rate.
class BackgroundController extends ChangeNotifier {
  BackgroundController(
    this._phone,
    this._sensor,
    this._recorder,
    this._navigation,
    this._settings, [
    this._indoor,
  ]);

  final PhoneSystem _phone;
  final HeartRateSensor _sensor;
  final Recorder _recorder;
  final NavigationController _navigation;
  final UserSettings _settings;
  final IndoorRide? _indoor;

  /// The heart rate comes every second. Nobody needs it that often in a
  /// notification.
  static const _textEvery = Duration(seconds: 10);

  StreamSubscription<SensorState>? _states;
  StreamSubscription<HealthSample>? _samples;
  bool _visible = true;
  bool _alive = false;
  String? _text;
  DateTime? _textTime;
  SensorState? _textState;
  int? _bpm;

  /// Whether Android leaves the app alone in the background. Null until known.
  bool? unrestricted;

  void start() {
    if (_states != null) return;
    _states = _sensor.states.listen((_) => _update());
    _samples = _sensor.samples.listen((s) {
      _bpm = s.value.round();
      _update();
    });
    _recorder.addListener(_update);
    _navigation.addListener(_update);
    _indoor?.addListener(_update);
    _settings.addListener(_update);
    unawaited(_checkBattery());
    _update();
  }

  /// Tells whether the app is on the screen. Android allows starting work in
  /// the background only from there.
  void setVisible(bool visible) {
    _visible = visible;
    if (!visible) return;
    unawaited(_checkBattery());
    _update();
  }

  Future<void> askUnrestricted() => _try(_phone.askBatteryUnrestricted);

  Future<void> _checkBattery() => _try(() async {
    final now = await _phone.batteryUnrestricted();
    if (now == unrestricted) return;
    unrestricted = now;
    notifyListeners();
  });

  void _update() {
    final state = _sensor.state;
    final pulse = _settings.backgroundPulse && state != SensorState.off;
    final alive = pulse || _recorder.active || _navigation.active;
    if (alive != _alive) {
      _alive = alive;
      unawaited(_try(() => _phone.keepAlive(alive)));
    }
    // A trainer is a Bluetooth device too, so the same notification serves it.
    final riding = switch (_indoor) {
      final indoor? => indoor.active && !indoor.isTrial,
      null => false,
    };
    if (!pulse && !riding) {
      if (_text != null) _show(null);
      return;
    }
    if (_text == null && !_visible) return;
    if (riding) {
      final text = tr('Indoor-Fahrt läuft', 'Indoor ride running');
      _textState = null;
      _textTime = DateTime.now();
      if (text != _text) _show(text);
      return;
    }
    final now = DateTime.now();
    final due =
        _text == null ||
        state != _textState ||
        now.difference(_textTime!) >= _textEvery;
    if (!due) return;
    _textState = state;
    final text = switch (state) {
      SensorState.connected when _bpm != null => tr(
        'Puls $_bpm bpm',
        'Heart rate $_bpm bpm',
      ),
      SensorState.notWorn => tr(
        'Der Tracker wird nicht getragen',
        'The tracker is not being worn',
      ),
      SensorState.noPulse => tr(
        'Kein Puls. Trägst du den Tracker?',
        'No heart rate. Are you wearing the tracker?',
      ),
      _ => tr('Sucht den Pulssensor …', 'Looking for the heart rate sensor …'),
    };
    _textTime = now;
    if (text != _text) _show(text);
  }

  void _show(String? text) {
    _text = text;
    unawaited(_try(() => _phone.showPulse(text)));
  }

  /// Everything here is a help. The app also works when Android refuses it.
  Future<void> _try(Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      if (kDebugMode) debugPrint('background: $e');
    }
  }

  @override
  void dispose() {
    _states?.cancel();
    _samples?.cancel();
    _recorder.removeListener(_update);
    _navigation.removeListener(_update);
    _indoor?.removeListener(_update);
    _settings.removeListener(_update);
    super.dispose();
  }
}
