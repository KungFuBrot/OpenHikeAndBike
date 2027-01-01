import 'dart:async';

import 'package:flutter/services.dart';

import '../language.dart';

/// A file from another app. [bytes] is null when it cannot be read.
typedef SharedFile = ({String name, Uint8List? bytes});

/// What the app asks of Android itself.
abstract class PhoneSystem {
  /// While [alive], swiping the app away does not end it.
  Future<void> keepAlive(bool alive);

  /// Shows [text] about the heart rate or an indoor ride in a notification, which lets the app
  /// receive it with the screen off. Null takes the notification away.
  Future<void> showPulse(String? text);

  /// Whether Android leaves the app alone in the background.
  Future<bool> batteryUnrestricted();

  /// Opens Android's question about that.
  Future<void> askBatteryUnrestricted();

  /// Opens the settings of Health Connect. False when there are none.
  Future<bool> openHealthConnect();

  /// Calls [onFiles] with the GPX files that other apps share with this one,
  /// also with those that started it.
  void receiveFiles(void Function(List<SharedFile> files) onFiles);
}

class AndroidSystem implements PhoneSystem {
  static const _system = MethodChannel('openfitbike/system');

  @override
  Future<void> keepAlive(bool alive) =>
      _system.invokeMethod<void>('keepAlive', alive);
  @override
  Future<void> showPulse(String? text) =>
      _system.invokeMethod<void>('showPulse', switch (text) {
        null => null,
        // Android's own texts would follow the phone and not the app.
        _ => {
          'title': text,
          'text': tr(
            'OpenHikeAndBike empfängt Daten über Bluetooth.',
            'OpenHikeAndBike receives data over Bluetooth.',
          ),
          'channel': tr(
            'Bluetooth im Hintergrund',
            'Bluetooth in the background',
          ),
        },
      });
  @override
  Future<bool> batteryUnrestricted() async =>
      await _system.invokeMethod<bool>('batteryUnrestricted') ?? true;
  @override
  Future<void> askBatteryUnrestricted() =>
      _system.invokeMethod<void>('askBatteryUnrestricted');
  @override
  Future<bool> openHealthConnect() async =>
      await _system.invokeMethod<bool>('openHealthConnect') ?? false;

  @override
  void receiveFiles(void Function(List<SharedFile> files) onFiles) {
    Future<void> take() async {
      final files = await _system.invokeListMethod<Map<Object?, Object?>>(
        'takeFiles',
      );
      if (files == null || files.isEmpty) return;
      onFiles([
        for (final f in files)
          (name: f['name'] as String? ?? '', bytes: f['bytes'] as Uint8List?),
      ]);
    }

    _system.setMethodCallHandler((call) async {
      if (call.method == 'filesArrived') await take();
    });
    // Those that came while the app was starting.
    unawaited(take());
  }
}

/// For the browser demo and tests.
class NoSystem implements PhoneSystem {
  const NoSystem();
  @override
  Future<void> keepAlive(bool alive) async {}
  @override
  Future<void> showPulse(String? text) async {}
  @override
  Future<bool> batteryUnrestricted() async => true;
  @override
  Future<void> askBatteryUnrestricted() async {}
  @override
  Future<bool> openHealthConnect() async => false;
  @override
  void receiveFiles(void Function(List<SharedFile> files) onFiles) {}
}
