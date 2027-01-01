import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

import '../language.dart';
import '../models.dart';
import 'bluetooth.dart';

export 'bluetooth.dart' show FoundSensor, SensorException;

enum SensorState {
  off,
  searching,
  connecting,
  connected,

  /// Connected, but it reports that it does not touch the skin.
  notWorn,

  /// Connected, but no heart rate comes. Most likely nobody wears it.
  noPulse;

  bool get isLinked => this == connected || isIdle;

  /// Linked, but not measuring anybody.
  bool get isIdle => this == notWorn || this == noPulse;
}

/// A live heart rate sensor.
abstract class HeartRateSensor {
  Stream<SensorState> get states;
  SensorState get state;

  /// Name of the chosen sensor, null when none is chosen.
  String? get name;
  Stream<HealthSample> get samples;

  /// Milliseconds between heartbeats, for sensors that send them.
  Stream<List<int>> get beats;

  /// Reconnects to the sensor chosen last time, if there is one.
  Future<void> restore();

  /// Looks for the chosen sensor right away instead of waiting out the pause
  /// between two tries.
  void hurry();

  /// Looks for sensors in range. Throws a [SensorException] when Bluetooth
  /// cannot be used.
  Stream<List<FoundSensor>> search();
  Future<void> choose(FoundSensor sensor);
  Future<void> forget();
}

/// Reads the heart rate out of a Heart Rate Measurement packet. Returns null
/// when the packet holds no usable value.
int? parseHeartRate(Uint8List data) {
  if (data.length < 2) return null;
  final flags = data[0];
  final wide = flags & 0x01 != 0;
  if (wide && data.length < 3) return null;
  // Bit 2: the sensor detects skin contact. Bit 1: it has contact.
  if (flags & 0x04 != 0 && flags & 0x02 == 0) return null;
  final bpm = wide ? data[1] | data[2] << 8 : data[1];
  return bpm < 25 || bpm > 250 ? null : bpm;
}

/// Whether the sensor touches the skin. Null when it cannot tell, which is
/// allowed and says nothing.
bool? parseContact(Uint8List data) =>
    data.isEmpty || data[0] & 0x04 == 0 ? null : data[0] & 0x02 != 0;

/// Reads the times between heartbeats out of a Heart Rate Measurement packet,
/// in milliseconds. Many sensors do not send them.
List<int> parseBeats(Uint8List data) {
  if (data.isEmpty || data[0] & 0x10 == 0) return const [];
  // Flags, then one or two bytes of heart rate, then two of energy if bit 3 is
  // set. The rest are the times, in 1024ths of a second.
  final start =
      1 + (data[0] & 0x01 != 0 ? 2 : 1) + (data[0] & 0x08 != 0 ? 2 : 0);
  return [
    for (var i = start; i + 1 < data.length; i += 2)
      ((data[i] | data[i + 1] << 8) * 1000 / 1024).round(),
  ];
}

/// Any watch, band or strap with the standard Bluetooth heart rate profile. A
/// Fitbit is one while "Share heart rate" is on in Google Health.
class BluetoothHeartRateSensor implements HeartRateSensor {
  static const _service = '0000180d-0000-1000-8000-00805f9b34fb';
  static const _measurement = '00002a37-0000-1000-8000-00805f9b34fb';
  static const _idKey = 'sensor.id';
  static const _nameKey = 'sensor.name';
  static const _scanTime = Duration(seconds: 20);
  static const _retryPause = Duration(seconds: 20);

  /// The pauses grow up to this, or looking for a band that lies in a drawer
  /// would empty the battery.
  static const _longestPause = Duration(minutes: 5);

  /// Without a packet for this long the link counts as dead.
  static const _silence = Duration(seconds: 20);

  /// Without a heart rate for this long nobody seems to wear the sensor. During
  /// sport it can lose the skin for a moment.
  static const _patience = Duration(seconds: 10);

  final _states = StreamController<SensorState>.broadcast();
  final _samples = StreamController<HealthSample>.broadcast();
  final _beats = StreamController<List<int>>.broadcast();
  SensorState _state = SensorState.off;
  FoundSensor? _chosen;

  /// Goes up whenever another sensor is chosen, which ends older loops.
  int _generation = 0;

  /// Whether a heart rate came over the current link.
  bool _hadPulse = false;

  /// Ends the pause between two tries.
  Completer<void>? _pause;

  @override
  void hurry() {
    final pause = _pause;
    if (pause != null && !pause.isCompleted) pause.complete();
  }

  @override
  Stream<SensorState> get states => _states.stream;
  @override
  SensorState get state => _state;
  @override
  String? get name => _chosen?.name;
  @override
  Stream<HealthSample> get samples => _samples.stream;
  @override
  Stream<List<int>> get beats => _beats.stream;

  void _set(SensorState state) {
    if (_state == state) return;
    _state = state;
    _states.add(state);
  }

  @override
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_idKey);
    if (id == null) return;
    // No permission dialog at app start: without the permission the user picks
    // the sensor again.
    if (!await UniversalBle.hasPermissions()) return;
    _chosen = FoundSensor(
      id,
      prefs.getString(_nameKey) ?? tr('Pulssensor', 'Heart rate sensor'),
    );
    unawaited(_keepConnected(++_generation));
  }

  @override
  Stream<List<FoundSensor>> search() {
    StreamSubscription<FoundSensor>? scan;
    var cancelled = false;
    late final StreamController<List<FoundSensor>> out;
    out = StreamController(
      onListen: () async {
        try {
          await Bluetooth.prepare();
          if (cancelled) return;
          // End the connection loop, because it scans too.
          if (_state != SensorState.connected) _generation++;
          final found = <String, FoundSensor>{};
          out.add(const []);
          scan = _scan(const Duration(seconds: 60)).listen(
            (device) {
              found[device.id] = device;
              out.add(found.values.toList());
            },
            onError: out.addError,
            onDone: out.close,
          );
        } catch (e) {
          out.addError(e);
          unawaited(out.close());
        }
      },
      onCancel: () async {
        cancelled = true;
        await scan?.cancel();
        // Closed without a choice: go back to the sensor used before.
        if (_chosen != null && _state != SensorState.connected) {
          unawaited(_keepConnected(++_generation));
        }
      },
    );
    return out.stream;
  }

  Stream<FoundSensor> _scan(Duration time, {bool inBackground = false}) =>
      Bluetooth.scan(
        ScanFilter(withServices: [_service]),
        time,
        unnamed: tr('Pulssensor', 'Heart rate sensor'),
        inBackground: inBackground,
      );

  @override
  Future<void> choose(FoundSensor sensor) async {
    final generation = ++_generation;
    final old = _chosen;
    if (old != null && old.id != sensor.id) await _disconnect(old.id);
    _chosen = sensor;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_idKey, sensor.id);
    await prefs.setString(_nameKey, sensor.name);
    unawaited(_keepConnected(generation));
  }

  @override
  Future<void> forget() async {
    _generation++;
    final old = _chosen;
    _chosen = null;
    _set(SensorState.off);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_idKey);
    await prefs.remove(_nameKey);
    if (old != null) await _disconnect(old.id);
  }

  Future<void> _disconnect(String id) async {
    try {
      await UniversalBle.disconnect(id);
    } catch (_) {
      // It was not connected.
    }
  }

  /// Connects, and connects again after every loss, until another sensor is
  /// chosen or this one is forgotten.
  Future<void> _keepConnected(int generation) async {
    bool current() => generation == _generation;
    var wait = _retryPause;
    while (current()) {
      var sensor = _chosen!;
      var fellSilent = false;
      _hadPulse = false;
      try {
        // Some sensors send nothing while nobody wears them. Then the app looks
        // after them now and then, and the state stays what it is.
        if (!_state.isIdle) _set(SensorState.connecting);
        try {
          await UniversalBle.connect(
            sensor.id,
            timeout: const Duration(seconds: 12),
          );
        } catch (_) {
          if (!current()) return;
          // Bands change their Bluetooth address from time to time. Look for
          // the same name again.
          _set(SensorState.searching);
          FoundSensor? again;
          await for (final found in _scan(_scanTime, inBackground: true)) {
            if (!current()) return;
            if (found.id == sensor.id || found.name == sensor.name) {
              again = found;
              break;
            }
          }
          if (again == null) throw const SensorException('nicht gefunden');
          _set(SensorState.connecting);
          sensor = _chosen = again;
          await UniversalBle.connect(
            sensor.id,
            timeout: const Duration(seconds: 20),
          );
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_idKey, sensor.id);
        }
        if (!current()) return;
        fellSilent = await _receive(sensor, current);
      } catch (_) {
        // Out of range, sharing switched off or Bluetooth off. Try again.
      }
      if (!current()) return;
      if (_hadPulse) wait = _retryPause;
      await _disconnect(sensor.id);
      if (!fellSilent) _set(SensorState.searching);
      final pause = _pause = Completer<void>();
      final timer = Timer(wait, hurry);
      final started = DateTime.now();
      await pause.future;
      timer.cancel();
      final waitedOut = DateTime.now().difference(started) >= wait;
      wait = waitedOut
          ? Duration(seconds: min(wait.inSeconds * 2, _longestPause.inSeconds))
          : _retryPause;
    }
  }

  /// Passes on heart rate packets until the link breaks. Returns whether the
  /// sensor has only fallen silent.
  Future<bool> _receive(FoundSensor sensor, bool Function() current) async {
    final end = Completer<bool>();
    void finish({required bool silent}) {
      if (!end.isCompleted) end.complete(silent);
    }

    Timer? silence;
    void expectPacket() {
      silence?.cancel();
      silence = Timer(_silence, () => finish(silent: true));
    }

    bool? contact;
    void rest() {
      if (!current()) return;
      _set(contact == false ? SensorState.notWorn : SensorState.noPulse);
    }

    Timer? pulse;
    void expectPulse() {
      pulse?.cancel();
      pulse = Timer(_patience, rest);
    }

    final connection = UniversalBle.connectionStream(sensor.id).listen((on) {
      if (!on) finish(silent: false);
    });
    final values =
        UniversalBle.characteristicValueStream(sensor.id, _measurement).listen((
          data,
        ) {
          expectPacket();
          if (!current()) return;
          contact = parseContact(data);
          final bpm = parseHeartRate(data);
          if (bpm == null) {
            if (_state.isIdle) rest();
            return;
          }
          expectPulse();
          _hadPulse = true;
          _set(SensorState.connected);
          final beats = parseBeats(data);
          if (beats.isNotEmpty) _beats.add(beats);
          _samples.add(
            HealthSample(
              kind: HealthKind.heartRate,
              time: DateTime.now(),
              value: bpm.toDouble(),
              source: bluetoothSource,
            ),
          );
        });
    try {
      await UniversalBle.discoverServices(sensor.id);
      await UniversalBle.subscribeNotifications(
        sensor.id,
        _service,
        _measurement,
        // The first time, Android may show a pairing dialog here.
        timeout: const Duration(seconds: 45),
      );
      expectPacket();
      if (!_hadPulse) expectPulse();
      return await end.future;
    } finally {
      silence?.cancel();
      pulse?.cancel();
      await connection.cancel();
      await values.cancel();
    }
  }
}
