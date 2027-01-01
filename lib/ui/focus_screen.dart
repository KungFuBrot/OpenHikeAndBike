import 'dart:async';
import 'dart:math';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/effort.dart';
import '../logic/geo.dart';
import '../logic/route_profile.dart';
import '../logic/stats.dart';
import '../models.dart';
import '../services.dart';
import 'chart.dart';
import 'cockpit.dart';
import 'format.dart';
import 'indoor_screen.dart';
import 'motion.dart';
import 'opens_here.dart';
import 'ride_map.dart';
import 'ride_screen.dart';
import 'sport_picker.dart';
import 'stat_grid.dart';
import 'tour_controls.dart';
import 'way_bar.dart';

/// Opens the screen for what runs: the way outside, or the smart trainer.
Future<void> openFocus(BuildContext context) {
  final indoor = Services.of(context).indoor.active;
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => indoor ? const IndoorScreen() : const FocusScreen(),
    ),
  );
}

IconData turnIcon(TurnKind kind) => switch (kind) {
  TurnKind.straight => Icons.straight,
  TurnKind.slightLeft => Icons.turn_slight_left,
  TurnKind.left => Icons.turn_left,
  TurnKind.sharpLeft => Icons.turn_sharp_left,
  TurnKind.slightRight => Icons.turn_slight_right,
  TurnKind.right => Icons.turn_right,
  TurnKind.sharpRight => Icons.turn_sharp_right,
  TurnKind.keepLeft => Icons.fork_left,
  TurnKind.keepRight => Icons.fork_right,
  TurnKind.uTurn => Icons.u_turn_left,
  TurnKind.roundabout => Icons.roundabout_right,
  TurnKind.arrive => Icons.flag,
};

/// The one screen for the way, while a tour is recorded, a route is followed,
/// or both: map, turns, the most important numbers and the height profile.
class FocusScreen extends StatefulWidget {
  const FocusScreen({super.key});

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> with OpensHere, EndsTour {
  late final _services = Services.of(context);
  late final _navigation = _services.navigation;
  late final _recorder = _services.recorder;
  final _map = RideMapController();
  bool _follow = true;
  late final SteadyHeading _heading;

  /// Stays the same while following. Reading it from the map would catch
  /// values in the middle of a movement.
  double _zoom = RideMap.guideZoom;

  /// Where the map shows the user, before the first position the start of the
  /// route. The first rough positions do not move it.
  LatLng? _shown;

  /// The position that was used last. Recording and navigation both report it.
  TrackPoint? _seen;
  Place? _announced;

  /// The destination was reached while this screen was open.
  bool _celebrates = false;
  late bool _arrived;

  /// Keeps the time going while no positions arrive.
  final _clock = ValueNotifier(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final way = _navigation.route?.points ?? const <LatLng>[];
    _heading = SteadyHeading(startBearing(way));
    _shown = _position ?? way.firstOrNull;
    _seen = _point;
    _announced = _navigation.reached;
    _arrived = _navigation.arrived;
    _turn();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _clock.value++);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navigation.addListener(_onProgress);
      _recorder.addListener(_onProgress);
      if (_shown == null) _locate();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.dispose();
    _navigation.removeListener(_onProgress);
    _recorder.removeListener(_onProgress);
    super.dispose();
  }

  Future<void> _locate() async {
    await locate();
    if (!mounted || _shown != null || here == null) return;
    setState(() => _shown = here);
    if (_follow) _center();
  }

  TrackPoint? get _point =>
      _navigation.active ? _navigation.position : _recorder.lastPoint;

  /// On the line of the route while the user is near it.
  LatLng? get _position {
    final progress = _navigation.progress;
    if (progress != null && !progress.isOff) return progress.position;
    return _point?.position;
  }

  void _onProgress() {
    final reached = _navigation.reached;
    if (reached != null && !identical(reached, _announced)) {
      _announced = reached;
      showProblem(
        context,
        tr(
          'Zwischenziel erreicht: ${reached.name}',
          'Stop reached: ${reached.name}',
        ),
      );
    }
    if (_navigation.arrived != _arrived) {
      _arrived = _navigation.arrived;
      if (_arrived) setState(() => _celebrates = true);
    }
    final point = _point;
    if (point == null || identical(point, _seen)) return;
    _seen = point;
    _turn();
    final position = _position!;
    if (!isMovement(_shown, position, point.accuracy)) return;
    _shown = position;
    if (_follow) _center();
  }

  /// Takes over the direction of the ride. At a standstill GPS knows none.
  void _turn() {
    final p = _point;
    final sport = _navigation.route?.sport ?? _recorder.tour?.sport;
    final fastEnough = (p?.speed ?? 0) >= (sport?.minHeadingSpeed ?? 0);
    final exact = (p?.accuracy ?? 0) <= roughAccuracy;
    if (fastEnough && exact && p?.heading != null) _heading.add(p!.heading!);
  }

  void _center() {
    if (_shown case final shown?) _map.follow(shown, _zoom, _heading.degrees);
  }

  (PlannedRoute, List<RoutePart>, RouteProfile?)? _prepared;

  /// Calculated once per route: the map draws the line again for a new list.
  (List<RoutePart>, RouteProfile?) _partsOf(PlannedRoute route) {
    var known = _prepared;
    if (known == null || !identical(known.$1, route)) {
      known = _prepared = (
        route,
        routeParts(route, RouteColors.ways),
        RouteProfile.of(route),
      );
    }
    return (known.$2, known.$3);
  }

  Future<void> _record() async {
    final problem = await _services.startTour();
    if (problem != null && mounted) showProblem(context, problem);
  }

  /// Ends only the navigation while a tour goes on.
  Future<void> _endNavigation() async {
    final navigator = Navigator.of(context);
    if (!_recorder.active) {
      await _navigation.stop();
      navigator.pop();
      return;
    }
    final sure =
        _navigation.arrived ||
        await ask(
          context,
          tr('Navigation beenden?', 'End navigation?'),
          tr('Die Aufzeichnung läuft weiter.', 'The recording goes on.'),
          tr('Beenden', 'End'),
        );
    if (sure) await _navigation.stop();
  }

  Future<void> _end() => endTour(
    note: _navigation.active
        ? tr('Die Navigation endet auch.', 'The navigation ends too.')
        : null,
    after: _navigation.stop,
  );

  @override
  Widget build(BuildContext context) {
    if (isEnding) return const SavingPage();
    final bottom = MediaQuery.paddingOf(context).bottom;
    final page = Scaffold(
      body: Column(
        children: [
          ListenableBuilder(
            listenable: Listenable.merge([_navigation, _recorder]),
            builder: _buildTop,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            _navigation,
                            _recorder,
                          ]),
                          builder: _buildMap,
                        ),
                      ),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _navigation,
                        _recorder,
                        _services.live,
                        _services.settings,
                        _clock,
                      ]),
                      builder: (context, _) => _buildPanel(
                        context,
                        constraints.maxHeight - bottom - _leastMap,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return Stack(
      children: [
        page,
        if (_celebrates) const Positioned.fill(child: Confetti()),
      ],
    );
  }

  /// So much of the map stays, whatever the size of the display and the
  /// letters.
  static const _leastMap = 120.0;

  /// The next turn, or the name of the tour.
  Widget _buildTop(BuildContext context, Widget? _) {
    final route = _navigation.route;
    final progress = _navigation.progress;
    return Column(
      children: [
        if (route != null) _banner(context) else _title(context),
        // Already there before the first position, so that the map keeps its
        // size.
        if ((progress == null ? route?.vias.firstOrNull : progress.via)
            case final via?)
          _viaStrip(context, via.place, progress?.distanceToVia),
      ],
    );
  }

  Widget _buildMap(BuildContext context, Widget? _) {
    final route = _navigation.route;
    final shown = _shown;
    return Stack(
      children: [
        RideMap(
          controller: _map,
          ready: shown != null || mapReady(context),
          sport:
              route?.sport ?? _recorder.tour?.sport ?? _services.settings.sport,
          route: route?.points ?? const [],
          routeParts: route == null ? const [] : _partsOf(route).$1,
          track: _recorder.line,
          trackEnd: _recorder.lineEnd,
          trackBreaks: _recorder.breaks,
          destination: route?.destination.position,
          vias: [
            for (final v in route?.vias ?? const <Via>[]) v.place.position,
          ],
          position: _point == null ? here : shown,
          heading: _heading.degrees,
          guide: shown == null
              ? null
              : (position: shown, bearing: _heading.degrees),
          onReady: () {
            if (_follow) _center();
          },
          onMoved: () {
            if (_follow) setState(() => _follow = false);
          },
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 12,
          child: ListenableBuilder(
            listenable: _clock,
            builder: (_, _) => switch (_hint) {
              (final icon, final text) => Center(
                child: Chip(avatar: Icon(icon, size: 18), label: Text(text)),
              ),
              null => const SizedBox.shrink(),
            },
          ),
        ),
        if (!_follow)
          Positioned(
            right: 12,
            bottom: 36,
            child: FloatingActionButton.extended(
              heroTag: null,
              onPressed: () {
                setState(() => _follow = true);
                _zoom = _map.zoomFrom(15, RideMap.guideZoom);
                _center();
              },
              icon: const Icon(Icons.navigation),
              label: Text(tr('Zentrieren', 'Centre')),
            ),
          ),
      ],
    );
  }

  /// Shown on the map during a pause and while something is wrong.
  (IconData, String)? get _hint {
    if (!_recorder.active) return null;
    if (_recorder.paused) {
      final time = formatDuration(_recorder.resting);
      return (
        Icons.pause,
        _recorder.forgotPause
            ? tr(
                'Du bewegst dich, aber es ist Pause ($time)',
                'You are moving, but the tour is paused ($time)',
              )
            : tr('Pause seit $time', 'Paused for $time'),
      );
    }
    final point = _recorder.lastPoint;
    // The banner says so already.
    if (point == null) {
      return _navigation.active
          ? null
          : (Icons.gps_not_fixed, tr('Suche GPS …', 'Looking for GPS …'));
    }
    final accuracy = point.accuracy ?? 0;
    return accuracy > TrackStats.maxAccuracy
        ? (
            Icons.gps_not_fixed,
            tr(
              'GPS ungenau (± ${accuracy.round()} m)',
              'GPS inexact (± ${accuracy.round()} m)',
            ),
          )
        : null;
  }

  /// Takes the place of the turns on a tour without a route.
  Widget _title(BuildContext context) {
    final theme = Theme.of(context);
    final tour = _recorder.tour;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            const BackButton(),
            Icon(
              sportIcon(tour?.sport ?? _services.settings.sport),
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tour?.name ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context, double most) {
    final tour = _recorder.tour;
    final route = _navigation.route;
    final stats = tour == null ? const <Stat>[] : _stats(context, tour);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // With big letters the numbers scroll, so that some map is left.
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: max(0, most - 72)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            // In a pause the numbers rest, and it shows.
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
                      Expanded(child: _middle(context, tour, route)),
                      _speed(context),
                    ],
                  ),
                  if (route != null) _way(context, route, tour != null),
                  if (stats.isNotEmpty) StatGrid(stats, columns: 5),
                  ?_profile(context, route),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: tour == null ? _navigationButtons() : TourButtons(onEnd: _end),
        ),
      ],
    );
  }

  Widget _speed(BuildContext context) {
    final speed = _point?.speed;
    final stats = _recorder.active ? _recorder.stats : null;
    final sport = _recorder.tour?.sport ?? _navigation.route?.sport;
    final usual = sport == Sport.hiking ? 8 : 40;
    // A full ring for the usual top speed, or for the own one when it is
    // higher, in whole tens.
    final top = max(stats?.maxSpeed ?? 0, speed ?? 0) * 3.6;
    final full = top <= usual ? usual : (top / 10).ceil() * 10;
    final average = stats?.averageSpeed ?? 0;
    return RingGauge(
      part: speed == null ? null : speed * 3.6 / full,
      color: ChartColors.speed(context),
      mark: average * 3.6 / full,
      value: speed == null
          ? const Text('–')
          : CountUp(
              speed * 3.6,
              format: (v) => formatDecimal(v, 1),
              milliseconds: quickNumber,
            ),
      unit: 'km/h',
      symbol: Icon(
        sportIcon(sport ?? Sport.cycling),
        size: 22,
        color: ChartColors.speed(context),
      ),
      note: tr('Tempo', 'Speed'),
    );
  }

  /// Between the rings: time and distance of the tour, or what is left of the
  /// route.
  Widget _middle(BuildContext context, Tour? tour, PlannedRoute? route) {
    if (tour != null) {
      return TourNumbers(
        time: _recorder.elapsed,
        distance: _recorder.stats.distance,
        isPaused: _recorder.paused,
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        spacing: 10,
        children: [
          if (route != null) ...[
            LabelledNumber(tr('Noch', 'Left'), _left(route)),
            LabelledNumber(tr('Ankunft', 'Arrival'), _arrival(route)),
          ],
        ],
      ),
    );
  }

  /// The last metres to the exact place do not matter any more on arrival.
  String _left(PlannedRoute route) => formatDistance(
    _navigation.arrived ? 0 : _navigation.progress?.remaining ?? route.distance,
  );

  String _arrival(PlannedRoute route) => formatTime(
    DateTime.now().add(_navigation.progress?.remainingTime ?? route.duration),
  );

  /// How far the user is along the route.
  Widget _way(BuildContext context, PlannedRoute route, bool withNumbers) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final along = _navigation.progress?.along ?? 0;
    final left = _navigation.progress?.remaining ?? route.distance;
    return Column(
      children: [
        RouteBar(
          part: _navigation.arrived
              ? 1
              : along + left <= 0
              ? 0
              : along / (along + left),
          icon: sportIcon(route.sport),
        ),
        if (withNumbers)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final (label, value) in [
                (tr('Noch', 'Left'), _left(route)),
                (tr('Ankunft', 'Arrival'), _arrival(route)),
              ])
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      spacing: 6,
                      children: [
                        Text(label, style: faint),
                        Text(value, style: theme.textTheme.titleSmall),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  List<Stat> _stats(BuildContext context, Tour tour) {
    final stats = _recorder.stats;
    final settings = _services.settings;
    final body = settings.bodyFor(tour);
    final energy = settings.energyOf(_recorder.snapshot!);
    final cycling = tour.sport == Sport.cycling;
    return [
      Stat(
        tr('Ø Tempo', 'Avg. speed'),
        formatSpeed(stats.averageSpeed),
        icon: Icons.speed,
        color: ChartColors.speed(context),
      ),
      Stat(
        tr('Anstieg', 'Ascent'),
        '${stats.ascent.round()} m',
        icon: Icons.landscape,
        color: ChartColors.elevation(context),
      ),
      if (_recorder.steps case final steps?)
        Stat(
          tr('Schritte', 'Steps'),
          formatNumber(steps.toDouble()),
          icon: Icons.directions_walk,
          color: ChartColors.elevation(context),
        ),
      // Without a weight there is nothing to estimate from.
      if (body.weight != null) ...[
        Stat(
          tr('Energie', 'Energy'),
          energy == null ? '–' : formatEnergy(energy),
          icon: Icons.local_fire_department,
          color: ChartColors.power(context),
        ),
        if (cycling && !body.bike.hasMotor)
          Stat(
            tr('Leistung', 'Power'),
            switch (_recorder.paused
                ? null
                : currentPower(_recorder.track, body)) {
              final power? => formatPower(power),
              null => '–',
            },
            icon: Icons.bolt,
            color: ChartColors.power(context),
          ),
      ],
    ];
  }

  /// The heights of the route with the user on it, or of the way so far.
  Widget? _profile(BuildContext context, PlannedRoute? route) {
    final planned = route == null ? null : _partsOf(route).$2;
    if (planned == null && !_recorder.active) return null;
    final along = _navigation.progress?.along ?? 0;
    final points = planned?.points ?? _recorder.profile;
    final theme = Theme.of(context);
    if (points.length < 2) {
      return SizedBox(
        height: _profileHeight,
        child: Center(
          child: Text(
            tr(
              'Das Höhenprofil entsteht unterwegs.',
              'The elevation profile grows as you move.',
            ),
          ),
        ),
      );
    }
    final marker = planned == null ? points.last.x : along;
    return SizedBox(
      height: _profileHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(
                Icons.terrain,
                size: 16,
                color: ChartColors.elevation(context),
              ),
              Flexible(
                child: Text(
                  [
                    tr(
                      'Höhe ${valueAt(points, marker).round()} m',
                      'Elevation ${valueAt(points, marker).round()} m',
                    ),
                    if (planned != null)
                      tr(
                        'noch ${planned.climbAfter(along).round()} m bergauf',
                        '${planned.climbAfter(along).round()} m still to climb',
                      ),
                  ].join('  ·  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => LineChart(
                label: tr('Höhenprofil', 'Elevation profile'),
                points: points,
                color: ChartColors.elevation(context),
                height: constraints.maxHeight,
                maxGap: double.infinity,
                minSpanY: 20,
                marker: marker,
                formatX: formatDistance,
                formatY: (y) => '${y.round()} m',
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _profileHeight = 118.0;

  Widget _navigationButtons() => Row(
    children: [
      Expanded(
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: wideButton,
            shape: wideButtonShape,
          ),
          onPressed: _recorder.busy ? null : _record,
          icon: const Icon(Icons.fiber_manual_record),
          label: Text(tr('Aufzeichnen', 'Record')),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: wideButton,
            shape: wideButtonShape,
          ),
          onPressed: _endNavigation,
          child: Text(tr('Navigation beenden', 'End navigation')),
        ),
      ),
    ],
  );

  Widget _viaStrip(BuildContext context, Place place, double? distance) =>
      Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        padding: const EdgeInsets.only(left: 16, right: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          spacing: 8,
          children: [
            const Icon(Icons.pin_drop_outlined, size: 18),
            Expanded(
              child: Text(
                distance == null
                    ? tr('Zwischenziel: ${place.name}', 'Stop: ${place.name}')
                    : tr(
                        'Zwischenziel in ${formatDistance(distance)}: '
                            '${place.name}',
                        'Stop in ${formatDistance(distance)}: ${place.name}',
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: _navigation.rerouting || distance == null
                  ? null
                  : () async {
                      final problem = await _navigation.skipVia();
                      if (problem != null && context.mounted) {
                        showProblem(context, problem);
                      }
                    },
              child: Text(tr('Überspringen', 'Skip')),
            ),
          ],
        ),
      );

  Widget _banner(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = _navigation.progress;
    final off = progress?.isOff ?? false;
    final turn = progress?.turn;
    final (icon, title, subtitle) = switch (null) {
      _ when _navigation.arrived => (
        Icons.flag,
        tr('Ziel erreicht', 'Destination reached'),
        _navigation.route?.destination.name ?? '',
      ),
      _ when _navigation.rerouting => (
        Icons.sync,
        _navigation.route?.given ?? false
            ? tr('Weg zur Tour wird berechnet', 'Finding the way to the tour')
            : tr('Neue Route wird berechnet', 'Finding a new route'),
        '',
      ),
      _ when off => (
        Icons.wrong_location_outlined,
        tr('Abseits der Route', 'Off the route'),
        _navigation.message ??
            tr(
              '${formatDistance(progress!.offDistance)} entfernt',
              '${formatDistance(progress.offDistance)} away',
            ),
      ),
      _ when progress == null => (
        Icons.gps_not_fixed,
        tr('Suche GPS …', 'Looking for GPS …'),
        '',
      ),
      _ => (
        turnIcon(turn!.kind),
        formatTurnDistance(progress.distanceToTurn!),
        turn.kind == TurnKind.arrive
            ? tr('bis zum Ziel', 'to the destination')
            : turn.text,
      ),
    };
    final accent = accentOf(scheme);
    final ink = off ? scheme.onErrorContainer : accent.ink;
    // The ring around the sign closes over the last metres.
    final hiking = _navigation.route?.sport == Sport.hiking;
    final leads = turn != null && !off && !_navigation.rerouting;
    final distance = leads ? progress!.distanceToTurn! : double.infinity;
    return SafeArea(
      bottom: false,
      child: AnimatedContainer(
        duration: motion(context, 400),
        margin: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: off
                ? [scheme.errorContainer, scheme.errorContainer]
                : accent.colors,
          ),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TurnSign(
                icon: icon,
                color: ink,
                turn: turn?.pointIndex,
                nearness: _navigation.arrived
                    ? 1
                    : 1 - distance / (hiking ? 100 : 300),
                isUrgent:
                    !_navigation.arrived && distance <= (hiking ? 25 : 60),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: ConstrainedBox(
                  // Room for two lines below the title. A banner that grows
                  // and shrinks would change the size of the map.
                  constraints: BoxConstraints(
                    minHeight: MediaQuery.textScalerOf(context).scale(84),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          title,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: ink,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_recorder.active)
                IconButton(
                  tooltip: tr('Navigation beenden', 'End navigation'),
                  onPressed: _endNavigation,
                  icon: Icon(Icons.close, color: ink),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
