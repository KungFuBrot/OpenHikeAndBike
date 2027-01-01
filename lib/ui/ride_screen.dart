import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/geo.dart';
import '../models.dart';
import '../services.dart';
import 'battery_hint.dart';
import 'focus_screen.dart';
import 'opens_here.dart';
import 'ride_map.dart';
import 'sensor_sheet.dart';
import 'sport_picker.dart';
import 'visible_builder.dart';

void showProblem(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));

/// Starts a tour. While one runs, shows the way so far.
class RideScreen extends StatefulWidget {
  const RideScreen({super.key});

  @override
  State<RideScreen> createState() => _RideScreenState();
}

class _RideScreenState extends State<RideScreen> with OpensHere {
  late final _services = Services.of(context);
  late final _recorder = _services.recorder;
  final _map = RideMapController();
  bool _follow = true;
  bool _wasActive = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recorder.addListener(_onRecorder);
      _locate();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible) {
      // The map rested, so it catches up.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _center(_map.move);
      });
    }
    _visible = visible;
  }

  @override
  void dispose() {
    _recorder.removeListener(_onRecorder);
    super.dispose();
  }

  void _onRecorder() {
    if (_recorder.active != _wasActive) {
      _wasActive = _recorder.active;
      if (_wasActive) _follow = true;
    }
    // The way on the smart trainer is a virtual one.
    if (_recorder.indoor) return;
    final point = _recorder.lastPoint;
    final before = here;
    if (point == null || !isMovement(before, point.position, point.accuracy)) {
      return;
    }
    here = point.position;
    // Nobody sees a hidden map, and moving it costs battery.
    if (!_visible) return;
    final corrected =
        before != null && distanceBetween(before, point.position) > 25;
    _center(corrected ? _map.glide : _map.move);
  }

  /// Shows the user in the middle, unless they look around on the map.
  void _center(void Function(LatLng, double) move) {
    if (here case final here? when _follow) move(here, _map.zoomFrom(13, 16));
  }

  Future<void> _locate() async {
    if (await locate()) _center(_map.glide);
  }

  Future<void> _start() async {
    final problem = await _services.startTour(_services.settings.sport);
    if (!mounted) return;
    if (problem != null) return showProblem(context, problem);
    await openFocus(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    appBar: AppBar(title: Text(tr('Unterwegs', 'Record'))),
    body: Column(
      children: [
        Expanded(
          child: VisibleBuilder(
            listenable: Listenable.merge([_recorder, _services.navigation]),
            builder: _buildMap,
          ),
        ),
        VisibleBuilder(
          listenable: Listenable.merge([
            _recorder,
            _services.settings,
            _services.live,
          ]),
          builder: _buildPanel,
        ),
      ],
    ),
  );

  Widget _buildMap(BuildContext context) => Stack(
    children: [
      RideMap(
        controller: _map,
        ready: mapReady(context),
        sport: _recorder.tour?.sport ?? _services.settings.sport,
        track: _recorder.indoor ? const [] : _recorder.line,
        trackEnd: _recorder.indoor ? const [] : _recorder.lineEnd,
        trackBreaks: _recorder.indoor ? const {} : _recorder.breaks,
        route: _services.navigation.route?.points ?? const [],
        position: here,
        onReady: () => _center(_map.move),
        onMoved: () => _follow = false,
      ),
      Positioned(
        right: 12,
        bottom: 36,
        child: FloatingActionButton.small(
          heroTag: null,
          tooltip: tr('Zu meiner Position', 'To my position'),
          onPressed: () {
            _follow = true;
            _center(_map.glide);
            if (!_recorder.active) _locate();
          },
          child: const Icon(Icons.my_location),
        ),
      ),
    ],
  );

  /// During a tour everything is on the focus screen, and the bar below the
  /// pages leads there.
  Widget _buildPanel(BuildContext context) => _recorder.active
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              SportPicker(
                sport: _services.settings.sport,
                onChanged: _services.settings.chooseSport,
              ),
              if (_services.settings.sport == Sport.cycling)
                BikePicker(
                  bike: _services.settings.bike,
                  onChanged: _services.settings.chooseBike,
                )
              else
                const SizedBox(height: 12),
              if (_services.live.sensorName == null)
                // Not needed: a tour also works without a sensor.
                TextButton.icon(
                  onPressed: () => showSensorSheet(context),
                  icon: const Icon(Icons.favorite_outline, size: 18),
                  label: Text(
                    tr('Puls mit aufzeichnen', 'Record heart rate too'),
                  ),
                ),
              const BatteryHint(),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: _recorder.busy ? null : _start,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start'),
              ),
            ],
          ),
        );
}
