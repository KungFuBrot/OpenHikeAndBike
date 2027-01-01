import 'dart:async';
import 'dart:math';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/indoor_ride.dart';
import '../controllers/user_settings.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/indoor_route.dart';
import '../logic/virtual_bike.dart';
import '../models.dart';
import '../services.dart';
import '../services/trainer.dart';
import 'chart.dart';
import 'cockpit.dart';
import 'format.dart';
import 'motion.dart';
import 'road_view.dart';
import 'route_thumbnail.dart';
import 'stat_grid.dart';
import 'tour_controls.dart';

/// The focus screen for a ride on the smart trainer: the virtual road in place
/// of the map, and the resistance in place of the turns.
class IndoorScreen extends StatefulWidget {
  const IndoorScreen({super.key});

  @override
  State<IndoorScreen> createState() => _IndoorScreenState();
}

class _IndoorScreenState extends State<IndoorScreen> with EndsTour {
  late final _services = Services.of(context);
  late final _recorder = _services.recorder;
  late final _ride = _services.indoor;

  /// Kept while the screen closes, when the ride has already ended.
  late final IndoorRoute _route = _ride.route!;
  late final List<LatLng>? _shape = _route.isLoop
      ? null
      : outline(_route.points, limit: 200);

  /// The finish was reached while this screen was open.
  bool _celebrates = false;
  late bool _arrived;

  @override
  void initState() {
    super.initState();
    _arrived = _ride.arrived;
    _ride.addListener(_onRide);
  }

  @override
  void dispose() {
    _ride.removeListener(_onRide);
    super.dispose();
  }

  void _onRide() {
    if (_ride.arrived == _arrived) return;
    _arrived = _ride.arrived;
    if (_arrived) setState(() => _celebrates = true);
  }

  Future<void> _end() async {
    if (!_ride.isTrial) return endTour(after: _ride.stop);
    final sure = await ask(
      context,
      tr('Probefahrt beenden?', 'End the test ride?'),
      tr(
        'Ohne Rolle wird nichts gespeichert.',
        'Without a trainer nothing is saved.',
      ),
      tr('Beenden', 'End'),
    );
    if (!sure || !mounted) return;
    final navigator = Navigator.of(context);
    await _recorder.discard();
    await _ride.stop();
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    if (isEnding) return const SavingPage();
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Stack(
      children: [
        Scaffold(
          body: Column(
            children: [
              ListenableBuilder(listenable: _ride, builder: _title),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Column(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Stack(
                              children: [
                                Positioned.fill(child: RoadView(_ride)),
                                Positioned.fill(
                                  child: ListenableBuilder(
                                    listenable: Listenable.merge([
                                      _ride,
                                      _recorder,
                                    ]),
                                    builder: _signs,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SafeArea(
                        top: false,
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            _ride,
                            _recorder,
                            _services.live,
                            _services.settings,
                          ]),
                          builder: (context, _) => _panel(
                            context,
                            constraints.maxHeight - bottom - _leastRoad,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_celebrates) const Positioned.fill(child: Confetti()),
      ],
    );
  }

  /// So much of the road stays, whatever the size of the display and the
  /// letters.
  static const _leastRoad = 160.0;

  Widget _title(BuildContext context, Widget? _) {
    final theme = Theme.of(context);
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            const BackButton(),
            Icon(Icons.pedal_bike, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _route.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
            if (_ride.isTrial || _route.isLoop)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _ride.isTrial
                      ? tr('Probefahrt', 'Test ride')
                      : tr('Runde ${_ride.lap}', 'Lap ${_ride.lap}'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// What stands in front of the road: power, milestone, the shape of a planned
  /// route and hints.
  Widget _signs(BuildContext context, Widget? _) {
    final shape = _shape;
    final hint = _hint;
    return Stack(
      children: [
        Positioned(
          left: 10,
          top: 10,
          child: _PowerSign(
            _ride.shownWatts,
            _services.settings.thresholdPower ?? UserSettings.usualThreshold,
          ),
        ),
        Positioned(right: 10, top: 10, child: _Milestone(_route, _ride.along)),
        if (shape != null && hint == null)
          Positioned(
            left: 10,
            bottom: 10,
            child: RouteThumbnail(
              shape,
              fallback: Icons.route,
              size: 76,
              marked: _route.positionAt(_ride.position),
            ),
          ),
        if (hint case (final icon, final text, final isGone)?)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      Icon(icon, size: 18),
                      Flexible(child: Text(text)),
                      if (isGone)
                        TextButton(
                          onPressed: _ride.trainer.reconnect,
                          child: Text(tr('Neu verbinden', 'Reconnect')),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// With a button to connect again when the third is true.
  (IconData, String, bool)? get _hint {
    final trainer = _ride.trainer;
    if (!_ride.isTrial) {
      if (trainer.state == TrainerState.gone) {
        return (
          Icons.bluetooth_disabled,
          tr(
            'Die Rolle antwortet nicht. Hat sie Strom?',
            'The trainer does not answer. Does it have power?',
          ),
          true,
        );
      }
      if (trainer.state == TrainerState.lost) {
        final attempt = trainer.attempt;
        return (
          Icons.bluetooth_searching,
          attempt == 0
              ? tr('Verbinde mit der Rolle …', 'Connecting to the trainer …')
              : tr(
                  'Verbindung zur Rolle verloren. '
                      'Versuch $attempt von ${Trainer.tries} …',
                  'Lost the trainer. Try $attempt of ${Trainer.tries} …',
                ),
          false,
        );
      }
    }
    if (_recorder.paused) {
      final time = formatDuration(_recorder.resting);
      return (Icons.pause, tr('Pause seit $time', 'Paused for $time'), false);
    }
    if (_ride.arrived) {
      return (Icons.flag, tr('Ziel erreicht', 'Destination reached'), false);
    }
    if (trainer.problem case final problem? when !_ride.isTrial) {
      return (Icons.info_outline, problem, false);
    }
    return null;
  }

  Widget _panel(BuildContext context, double most) {
    final tour = _recorder.snapshot;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // With big letters the numbers scroll, so that some road is left.
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: max(0, most - 72)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: AnimatedOpacity(
              opacity: _recorder.paused ? 0.65 : 1,
              duration: motion(context, 400),
              child: Column(
                spacing: 8,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      PulseRing(_services),
                      Expanded(
                        child: TourNumbers(
                          time: _recorder.elapsed,
                          distance: _recorder.stats.distance,
                          isPaused: _recorder.paused,
                        ),
                      ),
                      _speed(context),
                    ],
                  ),
                  if (tour != null) StatGrid(_stats(context, tour), columns: 5),
                  _profile(context),
                  _ResistanceBar(_ride),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: TourButtons(onEnd: _end),
        ),
      ],
    );
  }

  Widget _speed(BuildContext context) {
    final speed = _ride.speed * 3.6;
    final average = _recorder.stats.averageSpeed * 3.6;
    final full = max(speed, _recorder.stats.maxSpeed * 3.6) <= 40 ? 40 : 72;
    return RingGauge(
      part: speed / full,
      color: ChartColors.speed(context),
      mark: average / full,
      value: CountUp(
        speed,
        format: (v) => formatDecimal(v, 1),
        milliseconds: quickNumber,
      ),
      unit: 'km/h',
      symbol: Icon(
        Icons.directions_bike,
        size: 22,
        color: ChartColors.speed(context),
      ),
      note: tr('Tempo', 'Speed'),
    );
  }

  List<Stat> _stats(BuildContext context, Tour tour) => [
    Stat(
      tr('Ø Leistung', 'Avg. power'),
      '${(tour.power ?? 0).round()} W',
      icon: Icons.bolt,
      color: ChartColors.power(context),
    ),
    if (_ride.cadence case final cadence?)
      Stat(
        tr('Trittfrequenz', 'Cadence'),
        '${cadence.round()} /min',
        icon: Icons.sync,
        color: ChartColors.speed(context),
      ),
    Stat(
      tr('Anstieg', 'Ascent'),
      '${tour.ascent.round()} m',
      icon: Icons.landscape,
      color: ChartColors.elevation(context),
    ),
    if (_services.settings.energyOf(tour) case final energy?)
      Stat(
        tr('Energie', 'Energy'),
        formatEnergy(energy),
        icon: Icons.local_fire_department,
        color: ChartColors.power(context),
      ),
  ];

  /// The whole way with the user on it.
  Widget _profile(BuildContext context) {
    final theme = Theme.of(context);
    final along = _ride.along;
    final left = formatDistance(_route.length - along);
    final climb = _route.climbAfter(along).round();
    return SizedBox(
      height: 96,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            [
              _route.isLoop
                  ? tr('Noch $left in dieser Runde', '$left left in this lap')
                  : tr('Noch $left', '$left left'),
              if (_route.hasHeights)
                tr('noch $climb m bergauf', '$climb m still to climb'),
            ].join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(child: GradientProfile(_route, along: along)),
        ],
      ),
    );
  }
}

const _signInk = Color(0xFF1C2A3A);

/// The power with its zone. The road is always in daylight, so the colours do
/// not follow the theme.
class _PowerSign extends StatelessWidget {
  const _PowerSign(this.watts, this.threshold);
  final double watts;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shown = watts.round();
    final zone = PowerZone.of(watts, threshold);
    return Container(
      width: 132,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      decoration: BoxDecoration(
        color: _signInk.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$shown W',
              style: text.displaySmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              shown == 0 ? tr('Tritt los', 'Start pedalling') : zone.title,
              style: text.bodySmall?.copyWith(color: Colors.white),
            ),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: (watts / threshold / 1.5).clamp(0.0, 1.0),
              minHeight: 6,
              color: Color(zone.color),
              backgroundColor: Colors.white24,
            ),
          ),
        ],
      ),
    );
  }
}

/// A milestone with the kilometre, the gradient and what comes next.
class _Milestone extends StatelessWidget {
  const _Milestone(this.route, this.along);
  final IndoorRoute route;
  final double along;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final gradient = route.gradientAt(along);
    final top = route.toTop(along);
    final (sign, size) = (gradient < -0.05 ? '−' : '', gradient.abs());
    Widget line(String value, TextStyle? style) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(value, style: style?.copyWith(color: _signInk)),
    );
    return Container(
      width: 112,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        color: Color(0xFFF7F8F4),
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(40),
          bottom: Radius.circular(6),
        ),
      ),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            color: const Color(0xFFF2C21A),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: line(
              'km ${formatDecimal(along / 1000, 1)}',
              text.titleMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: Column(
              children: [
                line(
                  formatPercent('$sign${formatDecimal(size, 1)}'),
                  text.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                line(
                  top > 0
                      ? tr(
                          'Kuppe in ${formatDistance(top)}',
                          'Top in ${formatDistance(top)}',
                        )
                      : tr(
                          '${route.heightAt(along).round()} m Höhe',
                          '${route.heightAt(along).round()} m high',
                        ),
                  text.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What sets the resistance, and how hard it is.
class _ResistanceBar extends StatelessWidget {
  const _ResistanceBar(this.ride);
  final IndoorRide ride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offset = ride.offset;
    final (label, value) = ride.isTrial
        ? (tr('Deine Leistung', 'Your power'), '${ride.trialPower} W')
        : ride.mode == Resistance.power
        ? (tr('Ziel', 'Target'), '${ride.target} W')
        : (
            tr('Widerstand', 'Resistance'),
            formatPercent(
              '${offset > 0
                  ? '+'
                  : offset < 0
                  ? '−'
                  : '±'}'
              '${formatDecimal(offset.abs(), 1)}',
            ),
          );
    return Row(
      spacing: 8,
      children: [
        if (!ride.isTrial)
          Flexible(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SegmentedButton<Resistance>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: Resistance.route,
                    label: Text(tr('Strecke', 'Route')),
                  ),
                  ButtonSegment(
                    value: Resistance.power,
                    label: Text(tr('Zielleistung', 'Target power')),
                  ),
                ],
                selected: {ride.mode},
                onSelectionChanged: (m) => ride.choose(m.single),
              ),
            ),
          ),
        Expanded(
          flex: 2,
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: tr('Leichter', 'Easier'),
                onPressed: () => ride.adjust(-1),
                icon: const Icon(Icons.remove),
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    children: [
                      Text(label, style: theme.textTheme.bodySmall),
                      Text(value, style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
              IconButton.filledTonal(
                tooltip: tr('Schwerer', 'Harder'),
                onPressed: () => ride.adjust(1),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
