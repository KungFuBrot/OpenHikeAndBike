import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../language.dart';
import '../logic/indoor_route.dart' show maxTrainerGradient;
import 'bluetooth.dart';

enum TrainerState {
  off,
  connecting,
  connected,

  /// The link broke, and the app tries again by itself.
  lost,

  /// The app has given up. The user can try again.
  gone,
}

/// A smart trainer: tells the power and sets the resistance. Tells its
/// listeners when [state] or [problem] changes, but not about every power.
abstract class Trainer extends ChangeNotifier {
  TrainerState get state;

  /// Name of the trainer, null when there is none.
  String? get name;

  /// Watts on the pedals, 0 when nothing came for some seconds.
  int get watts;

  /// Turns per minute, null for trainers that do not send them.
  double? get cadence;

  /// What does not work although it is connected, in words for the user.
  String? get problem;

  /// Which try to reconnect runs, from 1 to [tries]. 0 when the user asked for
  /// it.
  int get attempt;
  static const tries = 5;

  /// Looks for trainers in range. Throws a [SensorException] when Bluetooth
  /// cannot be used.
  Stream<List<FoundSensor>> search();

  /// Throws a [SensorException] when it does not work.
  Future<void> connect(FoundSensor trainer);

  /// Tries the same trainer again.
  Future<void> reconnect();

  /// Makes it as hard as a road with this gradient in percent.
  void climb(double gradient);

  /// Keeps the power the same, however fast the user pedals.
  void hold(int watts);

  /// Takes the resistance away and lets the trainer go.
  Future<void> release();
}

/// What a trainer reports in one packet.
class TrainerData {
  const TrainerData({this.watts, this.cadence});
  final int? watts;
  final double? cadence;
}

/// Reads an Indoor Bike Data packet. Its flags tell which fields follow.
TrainerData parseTrainerData(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 2) return const TrainerData();
  final flags = data.getUint16(0, Endian.little);
  bool has(int bit) => flags & 1 << bit != 0;
  final before =
      2 +
      // The speed is there when its bit is not set.
      (has(0) ? 0 : 2) +
      (has(1) ? 2 : 0);
  final cadenceAt = before;
  final wattsAt =
      before +
      (has(2) ? 2 : 0) +
      (has(3) ? 2 : 0) +
      // Distance and resistance.
      (has(4) ? 3 : 0) +
      (has(5) ? 2 : 0);
  return TrainerData(
    cadence: has(2) && bytes.length >= cadenceAt + 2
        ? data.getUint16(cadenceAt, Endian.little) / 2
        : null,
    watts: has(6) && bytes.length >= wattsAt + 2
        ? data.getInt16(wattsAt, Endian.little)
        : null,
  );
}

/// What the app tells a trainer.
abstract final class TrainerCommand {
  static const _requestControl = 0x00;
  static const _hold = 0x05;
  static const _start = 0x07;
  static const _stop = 0x08;
  static const _climb = 0x11;

  static final requestControl = Uint8List.fromList([_requestControl]);
  static final start = Uint8List.fromList([_start]);
  static final stop = Uint8List.fromList([_stop, 1]);

  static Uint8List climb(double gradient) {
    // No wind, then the gradient in hundredths of a percent, rolling
    // resistance 0.004 and air drag 0.51 kg/m.
    final data = ByteData(7)
      ..setUint8(0, _climb)
      ..setInt16(1, 0, Endian.little)
      ..setInt16(3, (gradient * 100).round(), Endian.little)
      ..setUint8(5, 40)
      ..setUint8(6, 51);
    return data.buffer.asUint8List();
  }

  static Uint8List hold(int watts) {
    final data = ByteData(3)
      ..setUint8(0, _hold)
      ..setInt16(1, watts, Endian.little);
    return data.buffer.asUint8List();
  }
}

/// The Bluetooth connection below [FtmsTrainer], which tests replace.
abstract class TrainerLink {
  Stream<FoundSensor> search();

  /// Connects and passes on packets until [onLost]. Returns whether the trainer
  /// also takes commands.
  Future<bool> open(
    String id, {
    required void Function(Uint8List) onData,
    required void Function(Uint8List) onAnswer,
    required void Function() onLost,
  });
  Future<void> write(Uint8List command);
  Future<void> close();
}

/// Any trainer with the standard Bluetooth fitness machine profile (FTMS). Made
/// for the Van Rysel D100.
class FtmsTrainer extends Trainer {
  FtmsTrainer([TrainerLink? link, this._second = const Duration(seconds: 1)])
    : _link = link ?? BluetoothTrainerLink();

  final TrainerLink _link;

  /// Shorter in tests.
  final Duration _second;

  TrainerState _state = TrainerState.off;
  FoundSensor? _trainer;
  String? _problem;
  int _attempt = 0;
  int _watts = 0;
  double? _cadence;
  final _sinceData = Stopwatch();

  /// Goes up whenever the user connects or lets go, which ends older tries.
  int _generation = 0;

  /// Waiting commands by their kind. Only the newest of a kind matters.
  var _waiting = <int, Uint8List>{};
  Future<void>? _sending;
  Future<void>? _releasing;
  Completer<int>? _answer;
  int? _asked;
  bool _wasRefused = false;
  bool _takesCommands = false;

  @override
  TrainerState get state => _state;
  @override
  String? get name => _trainer?.name;
  @override
  String? get problem => _problem;
  @override
  int get attempt => _attempt;
  @override
  int get watts =>
      _state == TrainerState.connected && _sinceData.elapsed < _second * 3
      ? _watts
      : 0;
  @override
  double? get cadence => _cadence;

  void _set(TrainerState state) {
    _state = state;
    notifyListeners();
  }

  void _report(String problem) {
    if (_problem == problem) return;
    _problem = problem;
    notifyListeners();
  }

  @override
  Stream<List<FoundSensor>> search() {
    final found = <String, FoundSensor>{};
    return _link.search().map((trainer) {
      found[trainer.id] = trainer;
      return found.values.toList();
    });
  }

  @override
  Future<void> connect(FoundSensor trainer) async {
    await _releasing;
    final generation = ++_generation;
    _trainer = trainer;
    _cadence = null;
    _set(TrainerState.connecting);
    try {
      await _open(generation);
    } catch (_) {
      if (generation == _generation) {
        _trainer = null;
        _set(TrainerState.off);
        await _close();
      }
      throw SensorException(
        tr(
          'Die Verbindung hat nicht geklappt. Schließe andere Apps wie Zwift, '
              'zieh kurz den Netzstecker der Rolle und versuche es noch einmal.',
          'The connection did not work. Close other apps such as Zwift, unplug '
              'the trainer for a moment and try again.',
        ),
      );
    }
  }

  @override
  Future<void> reconnect() => _reconnect(tries: 1);

  Future<void> _open(int generation) async {
    final id = _trainer!.id;
    final takesCommands = await _link.open(
      id,
      onData: (bytes) {
        if (generation == _generation) _onData(parseTrainerData(bytes));
      },
      onAnswer: _onAnswer,
      onLost: () {
        if (generation == _generation && _state == TrainerState.connected) {
          unawaited(_reconnect(tries: Trainer.tries));
        }
      },
    );
    if (generation != _generation) throw const SensorException('');
    _takesCommands = takesCommands;
    _waiting = {};
    _wasRefused = false;
    _problem = takesCommands
        ? null
        : tr(
            'Die Rolle sendet Werte, lässt sich aber nicht steuern. Der '
                'Widerstand bleibt gleich.',
            'The trainer sends values but takes no commands. The resistance '
                'stays the same.',
          );
    _sinceData
      ..reset()
      ..start();
    // Before the listeners hear of it, because they send the resistance.
    _state = TrainerState.connected;
    _send(TrainerCommand.requestControl);
    _send(TrainerCommand.start);
    notifyListeners();
  }

  void _onData(TrainerData data) {
    _sinceData.reset();
    final watts = data.watts;
    // More than that only comes from broken packets.
    if (watts != null && watts >= 0 && watts < 2500) _watts = watts;
    if (data.cadence case final cadence?) _cadence = cadence;
  }

  Future<void> _reconnect({required int tries}) async {
    if (_trainer == null) return;
    final generation = ++_generation;
    _watts = 0;
    for (var i = 1; i <= tries; i++) {
      _attempt = tries == 1 ? 0 : i;
      _set(TrainerState.lost);
      await Future<void>.delayed(_second * 1.2 * _attempt);
      if (generation != _generation) return;
      try {
        await _close();
        if (generation != _generation) return;
        return await _open(generation);
      } catch (_) {
        if (generation != _generation) return;
      }
    }
    await _close();
    if (generation == _generation) _set(TrainerState.gone);
  }

  @override
  void climb(double gradient) => _send(
    TrainerCommand.climb(
      gradient.clamp(-maxTrainerGradient, maxTrainerGradient),
    ),
  );

  @override
  void hold(int watts) => _send(TrainerCommand.hold(watts));

  void _send(Uint8List command) {
    if (!_takesCommands || _state != TrainerState.connected) return;
    _waiting[command.first] = command;
    _sendWaiting();
  }

  void _sendWaiting() {
    if (_waiting.isEmpty || _state != TrainerState.connected) return;
    _sending ??= _sendAll().whenComplete(() {
      _sending = null;
      // One may have come at the very end.
      _sendWaiting();
    });
  }

  /// Sends one command after the other and waits for each answer.
  Future<void> _sendAll() async {
    while (_waiting.isNotEmpty && _state == TrainerState.connected) {
      final kind = _waiting.keys.first;
      final command = _waiting.remove(kind)!;
      final answer = _answer = Completer<int>();
      _asked = kind;
      final generation = _generation;
      try {
        await _link.write(command);
        final result = await answer.future.timeout(
          _second * 2,
          onTimeout: () => 0,
        );
        // An answer from before a new connection says nothing.
        if (generation != _generation) continue;
        switch (result) {
          case 1:
            _wasRefused = false;
          // Somebody else has the control, or nobody. Ask for it, once.
          case 5 when !_wasRefused:
            _wasRefused = true;
            _waiting = {
              TrainerCommand._requestControl: TrainerCommand.requestControl,
              kind: command,
              ..._waiting,
            };
          case 2 || 3 when kind == TrainerCommand._climb:
            _report(
              tr(
                'Die Rolle nimmt keine Steigung an. Nutze „Zielleistung“.',
                'The trainer takes no gradient. Use “Target power”.',
              ),
            );
          case 2 || 3 when kind == TrainerCommand._hold:
            _report(
              tr(
                'Die Rolle nimmt keine Zielleistung an. Nutze „Strecke“.',
                'The trainer takes no target power. Use “Route”.',
              ),
            );
        }
      } catch (_) {
        // Try again, unless there is a newer one.
        if (generation == _generation) {
          _waiting.putIfAbsent(kind, () => command);
        }
        await Future<void>.delayed(_second * 0.3);
      }
    }
  }

  void _onAnswer(Uint8List bytes) {
    final answer = _answer;
    if (bytes.length < 3 || bytes[0] != 0x80 || bytes[1] != _asked) return;
    if (answer != null && !answer.isCompleted) answer.complete(bytes[2]);
  }

  @override
  Future<void> release() =>
      _releasing ??= _release().whenComplete(() => _releasing = null);

  Future<void> _release() async {
    // Ends running tries, but the last commands still need the link.
    _generation++;
    if (_state == TrainerState.connected) {
      climb(0);
      _send(TrainerCommand.stop);
      await _sending?.timeout(_second * 2, onTimeout: () {});
    }
    _trainer = null;
    _watts = 0;
    _cadence = null;
    _problem = null;
    _sinceData.stop();
    _set(TrainerState.off);
    await _close();
  }

  Future<void> _close() async {
    try {
      await _link.close();
    } catch (_) {
      // It was not connected.
    }
  }
}

class BluetoothTrainerLink implements TrainerLink {
  static const _service = '00001826-0000-1000-8000-00805f9b34fb';
  static const _data = '00002ad2-0000-1000-8000-00805f9b34fb';
  static const _control = '00002ad9-0000-1000-8000-00805f9b34fb';

  String? _id;
  final _listeners = <StreamSubscription<void>>[];

  @override
  Stream<FoundSensor> search() async* {
    await Bluetooth.prepare();
    yield* Bluetooth.scan(
      ScanFilter(
        withServices: [_service],
        // Some trainers do not advertise the service.
        withNamePrefix: ['VANRYSEL', 'Van Rysel'],
      ),
      const Duration(seconds: 60),
      unnamed: tr('Rollentrainer', 'Smart trainer'),
    );
  }

  @override
  Future<bool> open(
    String id, {
    required void Function(Uint8List) onData,
    required void Function(Uint8List) onAnswer,
    required void Function() onLost,
  }) async {
    _id = id;
    await UniversalBle.connect(id, timeout: const Duration(seconds: 20));
    _listeners.addAll([
      UniversalBle.connectionStream(id).listen((on) {
        if (!on) onLost();
      }),
      UniversalBle.characteristicValueStream(id, _data).listen(onData),
      UniversalBle.characteristicValueStream(id, _control).listen(onAnswer),
    ]);
    await UniversalBle.discoverServices(id);
    await UniversalBle.subscribeNotifications(id, _service, _data);
    try {
      await UniversalBle.subscribeIndications(id, _service, _control);
      return true;
    } catch (_) {
      // It only sends values.
      return false;
    }
  }

  @override
  Future<void> write(Uint8List command) =>
      UniversalBle.write(_id!, _service, _control, command);

  @override
  Future<void> close() async {
    for (final listener in _listeners) {
      await listener.cancel();
    }
    _listeners.clear();
    final id = _id;
    _id = null;
    if (id != null) await UniversalBle.disconnect(id);
  }
}
