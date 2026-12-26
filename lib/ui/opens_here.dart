import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';

import '../logic/geo.dart';
import '../models.dart';
import '../services.dart';
import 'swipe_tabs.dart';

/// For a page whose map opens where the user is.
///
/// GPS needs a few seconds for its first position. A map that opens before
/// that shows the whole country and then jumps. So the map waits for the
/// position the phone still knows, or a moment for a new one.
mixin OpensHere<T extends StatefulWidget> on State<T> {
  static const patience = Duration(seconds: 4);

  /// Older than this, the user may be somewhere else by now.
  static const fresh = Duration(minutes: 10);

  LatLng? here;
  bool _located = false;
  bool _opened = false;
  Timer? _impatient;

  /// Whether the map can open. Once open, it stays.
  bool mapReady(BuildContext context) =>
      _opened = _opened || _located && TabAtRest.of(context);

  /// Brings [here] up to date. Returns whether it is another place now.
  Future<bool> locate() async {
    final location = Services.of(context).location;
    final last = await location.last();
    if (!mounted) return false;
    if (last != null && DateTime.now().difference(last.time) < fresh) {
      _open(last);
    }
    _impatient?.cancel();
    _impatient = Timer(patience, () => _open(last));
    final now = await location.current();
    _impatient?.cancel();
    if (!mounted) return false;
    final moved =
        now != null && isMovement(here, now.position, now.accuracy ?? 0);
    if (moved) here = now.position;
    _open(last);
    return moved;
  }

  void _open(TrackPoint? known) => setState(() {
    here ??= known?.position;
    _located = true;
  });

  @override
  void dispose() {
    _impatient?.cancel();
    super.dispose();
  }
}
