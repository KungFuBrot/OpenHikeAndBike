import 'dart:async';

import 'package:universal_ble/universal_ble.dart';

import '../language.dart';

/// A Bluetooth device in range: a heart rate sensor or a smart trainer.
class FoundSensor {
  const FoundSensor(this.id, this.name);
  final String id;
  final String name;
}

/// What is wrong, in words for the user.
class SensorException implements Exception {
  const SensorException(this.message);
  final String message;
}

/// What the heart rate sensor and the smart trainer share.
abstract final class Bluetooth {
  /// Asks for the permission. Throws a [SensorException] when Bluetooth cannot
  /// be used.
  static Future<void> prepare() async {
    try {
      await UniversalBle.requestPermissions();
    } catch (_) {
      throw SensorException(
        tr(
          'Ohne die Berechtigung „Geräte in der Nähe“ findet die App kein Gerät.',
          'Without the “Nearby devices” permission the app cannot find a device.',
        ),
      );
    }
    final availability = await UniversalBle.getBluetoothAvailabilityState();
    if (availability == AvailabilityState.unsupported) {
      throw SensorException(
        tr(
          'Dieses Gerät hat kein Bluetooth LE.',
          'This device has no Bluetooth LE.',
        ),
      );
    }
    if (availability == AvailabilityState.poweredOff) {
      throw SensorException(
        tr('Bluetooth ist ausgeschaltet.', 'Bluetooth is switched off.'),
      );
    }
  }

  /// Ends the running scan. Only one can run at a time.
  static Future<void> Function()? _endScan;

  /// Whether the user waits for the running scan.
  static bool _isWanted = false;

  /// Looks for devices. A new scan ends the one before. Only one
  /// [inBackground] finds nothing instead while the user waits for another.
  static Stream<FoundSensor> scan(
    ScanFilter filter,
    Duration time, {
    required String unnamed,
    bool inBackground = false,
  }) {
    StreamSubscription<BleDevice>? listener;
    Timer? timer;
    var ended = false;
    late final StreamController<FoundSensor> out;

    Future<void> stop() async {
      try {
        await UniversalBle.stopScan();
      } catch (_) {
        // No scan was running.
      }
    }

    late final Future<void> Function() end;
    end = () async {
      if (ended) return;
      ended = true;
      timer?.cancel();
      await listener?.cancel();
      // Never that of somebody else.
      if (identical(_endScan, end)) {
        _endScan = null;
        _isWanted = false;
        await stop();
      }
      unawaited(out.close());
    };

    out = StreamController(
      onListen: () async {
        if (inBackground && _isWanted) return end();
        await _endScan?.call();
        if (ended) return;
        _endScan = end;
        _isWanted = !inBackground;
        listener = UniversalBle.scanStream.listen((device) {
          final name = device.name?.trim() ?? '';
          if (ended) return;
          out.add(FoundSensor(device.deviceId, name.isEmpty ? unnamed : name));
        });
        timer = Timer(time, end);
        try {
          await UniversalBle.startScan(scanFilter: filter);
          // Cancelled while the scan was starting.
          if (ended && _endScan == null) await stop();
        } catch (_) {
          if (ended) return;
          out.addError(
            SensorException(
              tr(
                'Die Bluetooth-Suche ist fehlgeschlagen.',
                'The Bluetooth search failed.',
              ),
            ),
          );
          await end();
        }
      },
      onCancel: end,
    );
    return out.stream;
  }
}
