import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/route_profile.dart';
import '../models.dart';
import '../services.dart';
import '../services/routing.dart';
import '../services/tour_finder.dart';
import 'chart.dart';
import 'format.dart';
import 'opens_here.dart';
import 'ride_map.dart';
import 'section_card.dart';
import 'stat_grid.dart';
import 'tour_info_screen.dart';
import 'tour_notes.dart';
import 'way_bar.dart';

String get busyHint => tr(
  'Der Dienst ist gerade stark ausgelastet. Das kann bis zu einer Minute '
      'dauern.',
  'The service is very busy right now. This can take up to a minute.',
);

/// The length of a signposted way and what kind it is.
List<String> factsOf(SignedWay way) => [
  // With side trips, and in towns with both sides of a street.
  '≈ ${formatDistance(way.length)}',
  if (way.isLoop) _loop,
  if (way.isLongDistance) tr('Fernweg', 'Long-distance route'),
  if (way.isMountainBike) 'Mountainbike',
];

String get _loop => tr('Rundtour', 'Round trip');

/// A ready-made tour before the user takes it: its line on the map, and below
/// that what matters for the choice.
class TourPreviewScreen extends StatefulWidget {
  const TourPreviewScreen({
    super.key,
    required GivenTour this.tour,
    this.route,
    this.canPlan = false,
  }) : way = null;

  /// A signposted way from the list. Its line is still missing.
  const TourPreviewScreen.of(SignedWay this.way, {super.key})
    : tour = null,
      route = null,
      canPlan = true;

  final SignedWay? way;
  final GivenTour? tour;

  /// What is known about [tour] already.
  final PlannedRoute? route;

  /// Offers to plan the tour. The page then closes with the [GivenTour].
  final bool canPlan;

  @override
  State<TourPreviewScreen> createState() => _TourPreviewScreenState();
}

class _TourPreviewScreenState extends State<TourPreviewScreen> {
  late final _services = Services.of(context);
  final _map = RideMapController();
  late GivenTour? _tour = widget.tour;

  /// The bare line at first, later with its details.
  PlannedRoute? _route;
  RouteProfile? _profile;
  List<RoutePart> _parts = const [];
  RouteColors _colors = RouteColors.ground;
  ({double known, String? problem})? _details;
  bool _isLoading = true;

  /// Why there is no line.
  String? _problem;

  /// Tells the user when the service for the line takes its time.
  Timer? _slow;
  bool _isSlow = false;

  LatLng? _here;
  bool _isMapLarge = false;

  /// The place under the finger in the elevation profile. Only the map changes
  /// with it.
  final _marked = ValueNotifier<LatLng?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _locate();
      _load();
    });
  }

  @override
  void dispose() {
    _slow?.cancel();
    _marked.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    final last = await _services.location.last();
    if (last == null || !mounted) return;
    if (DateTime.now().difference(last.time) < OpensHere.fresh) {
      setState(() => _here = last.position);
    }
  }

  Future<void> _load() async {
    setState(() {
      _problem = null;
      _details = null;
      _isLoading = true;
    });
    await _loadLine();
    if (!mounted) return;
    if (_tour case final tour?) await _loadDetails(tour);
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _loadLine() async {
    final way = widget.way;
    if (way == null || _tour != null) return;
    _isSlow = false;
    _slow?.cancel();
    _slow = Timer(
      const Duration(seconds: 6),
      () => setState(() => _isSlow = true),
    );
    GivenTour? tour;
    String? problem;
    try {
      tour = await _services.finder.load(way);
    } on RoutingException catch (e) {
      problem = e.message;
    }
    _slow?.cancel();
    if (!mounted) return;
    setState(() {
      _tour = tour;
      _problem = problem;
    });
  }

  /// Shows the line at once, and what BRouter knows about it after that.
  Future<void> _loadDetails(GivenTour tour) async {
    final library = _services.library;
    final known = widget.route ?? library.detailsOf(tour);
    if (known != null && known.sections.isNotEmpty) {
      return setState(() => _show(known));
    }
    if (_route == null) {
      setState(() => _show(plainRoute(tour, id: tour.fileId)));
    }
    final found = await _services.routing.follow(
      tour,
      id: _route!.id,
      wanted: () => mounted,
    );
    if (found == null) return;
    if (found.problem == null) unawaited(library.keepDetails(found.route));
    if (!mounted) return;
    setState(() {
      _details = (known: found.known, problem: found.problem);
      if (found.known > 0) _show(found.route);
    });
  }

  void _show(PlannedRoute route) {
    _route = route;
    _profile = RouteProfile.of(route);
    _parts = routeParts(route, _colors);
  }

  void _resizeMap() {
    setState(() => _isMapLarge = !_isMapLarge);
    // The map has to take its new size first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _map.fit(_route!.points, const EdgeInsets.all(40));
    });
  }

  String get _name => widget.way?.name ?? widget.tour!.name;

  @override
  Widget build(BuildContext context) {
    final tour = _tour;
    return Scaffold(
      appBar: AppBar(
        // The list scrolls below the map and not under this bar.
        notificationPredicate: (_) => false,
        title: Text(
          _name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => Flex(
            direction: constraints.maxWidth > constraints.maxHeight
                ? Axis.horizontal
                : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _mapArea(context)),
              if (!_isMapLarge) Expanded(child: _facts(context)),
            ],
          ),
        ),
      ),
      bottomNavigationBar: !widget.canPlan
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: tour == null
                      ? null
                      : () => Navigator.pop(context, tour),
                  icon: const Icon(Icons.route),
                  label: Text(tr('Tour planen', 'Plan this tour')),
                ),
              ),
            ),
    );
  }

  Widget _mapArea(BuildContext context) {
    final route = _route;
    if (route == null) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              spacing: 16,
              children: [
                if (_problem case final problem?) ...[
                  Text(problem, textAlign: TextAlign.center),
                  OutlinedButton(
                    onPressed: _load,
                    child: Text(tr('Noch einmal versuchen', 'Try again')),
                  ),
                ] else ...[
                  const CircularProgressIndicator(),
                  Text(
                    _isSlow
                        ? busyHint
                        : tr('Der Weg wird geladen …', 'Loading the route …'),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Stack(
      children: [
        ValueListenableBuilder(
          valueListenable: _marked,
          builder: (_, marked, _) => RideMap(
            controller: _map,
            sport: route.sport,
            route: route.points,
            routeParts: _parts,
            // The details change its colours, and it need not grow again.
            drawLines: _details == null,
            start: route.points.first,
            destination: route.points.last,
            position: _here,
            marked: marked,
            fit: route.points,
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: IconButton.filledTonal(
            tooltip: _isMapLarge
                ? tr('Karte verkleinern', 'Smaller map')
                : tr('Karte vergrößern', 'Larger map'),
            onPressed: _resizeMap,
            icon: Icon(_isMapLarge ? Icons.fullscreen_exit : Icons.fullscreen),
          ),
        ),
      ],
    );
  }

  Widget _facts(BuildContext context) {
    final theme = Theme.of(context);
    final tour = _tour;
    final route = _route;
    final facts = widget.way?.facts ?? tour?.facts;
    final isWaiting = _isLoading && _problem == null;
    return Column(
      children: [
        // Keeps its room, or the page would jump.
        SizedBox(
          height: 4,
          child: isWaiting && route != null
              ? const LinearProgressIndicator()
              : null,
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              Text(
                _kind(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              StatGrid(_stats(context)),
              const SizedBox(height: 12),
              _heights(context, isWaiting),
              _ways(context, isWaiting),
              if (route != null) _notes(context, tour!, route),
              if (facts != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.photo_library_outlined),
                  title: Text(tr('Infos und Bilder', 'Info and pictures')),
                  subtitle: Text(
                    tr(
                      'Texte, Fotos und Sehenswertes am Weg',
                      'Texts, photos and sights along the way',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: tour != null,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => TourInfoScreen(tour!),
                    ),
                  ),
                ),
              if (facts != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    tr('Weg: $mapAttribution', 'Route: $mapAttribution'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// What kind of tour it is and how far away.
  String _kind() {
    final way = widget.way;
    final tour = _tour;
    final here = _here;
    final isLoop = (way?.isLoop ?? false) || (tour?.isLoop ?? false);
    // A loop can begin anywhere.
    final away = here == null || tour == null
        ? 0.0
        : isLoop
        ? tour.distanceFrom(here)
        : distanceBetween(here, tour.points.first);
    return [
      (way?.sport ?? tour!.sport).tourLabel,
      if (isLoop) _loop,
      if (way != null) ...factsOf(way).skip(way.isLoop ? 2 : 1),
      if (way != null && way.detail.isNotEmpty) way.detail,
      if (away >= 100)
        isLoop
            ? tr(
                '${formatDistance(away)} entfernt',
                '${formatDistance(away)} away',
              )
            : tr(
                'beginnt ${formatDistance(away)} entfernt',
                'starts ${formatDistance(away)} away',
              ),
    ].join('  ·  ');
  }

  List<Stat> _stats(BuildContext context) {
    final route = _route;
    final profile = _profile;
    final way = widget.way;
    final hasDetails = route != null && route.sections.isNotEmpty;
    // Still on its way, or nobody knows.
    final unknown = _isLoading && _problem == null ? '…' : '–';
    final green = ChartColors.elevation(context);
    return [
      Stat(
        tr('Strecke', 'Distance'),
        route != null
            ? formatDistance(route.distance)
            : way != null
            ? factsOf(way).first
            : unknown,
        icon: Icons.route,
      ),
      Stat(
        tr('Dauer', 'Duration'),
        // Without the climbs it would be too short at first.
        route == null || _isLoading && !hasDetails
            ? unknown
            : formatRoughDuration(route.duration),
        icon: Icons.timer_outlined,
      ),
      Stat(
        tr('Anstieg', 'Ascent'),
        route != null && (hasDetails || profile != null)
            ? '${route.ascent.round()} m'
            : unknown,
        icon: Icons.trending_up,
        color: green,
      ),
      Stat(
        tr('Abstieg', 'Descent'),
        profile == null ? unknown : '${profile.descent.round()} m',
        icon: Icons.trending_down,
        color: green,
      ),
      Stat(
        tr('Höchster Punkt', 'Highest point'),
        profile == null ? unknown : '${profile.highest.round()} m',
        icon: Icons.landscape,
        color: green,
      ),
      switch (way?.sport ?? _tour!.sport) {
        Sport.cycling => Stat(
          Sport.cycling.pathLabel,
          hasDetails
              ? formatPercent('${(route.pathShare * 100).round()}')
              : unknown,
          icon: Icons.directions_bike,
        ),
        // On the scale of the Swiss Alpine Club, T1 to T6.
        Sport.hiking => Stat(
          tr('Schwierigkeit', 'Difficulty'),
          route == null || route.grade == 0 ? unknown : 'T${route.grade}',
          icon: Icons.hiking,
        ),
      },
    ];
  }

  Widget _heights(BuildContext context, bool isWaiting) {
    final profile = _profile;
    final route = _route;
    final theme = Theme.of(context);
    return SectionCard(
      title: tr('Höhenprofil', 'Elevation profile'),
      icon: Icons.terrain,
      color: ChartColors.elevation(context),
      children: [
        if (profile != null) ...[
          LineChart(
            key: ValueKey(route),
            label: tr('Höhenprofil', 'Elevation profile'),
            points: profile.points,
            color: ChartColors.elevation(context),
            height: _chartHeight,
            maxGap: double.infinity,
            minSpanY: 20,
            formatX: formatDistance,
            formatY: (y) => '${y.round()} m',
            onTouch: (x) =>
                _marked.value = x == null ? null : placeAlong(route!.points, x),
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'Wische über das Profil, dann zeigt die Karte die Stelle.',
              'Slide over the profile, and the map shows the place.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else
          _Gap(isWaiting, height: _chartHeight),
      ],
    );
  }

  static const _chartHeight = 130.0;

  Widget _ways(BuildContext context, bool isWaiting) {
    final route = _route;
    return SectionCard(
      title: tr('Wegbeschaffenheit', 'Ground and ways'),
      icon: Icons.texture,
      children: [
        if (route != null && route.sections.isNotEmpty)
          WayBar(
            route,
            colors: _colors,
            onChanged: (colors) => setState(() {
              _colors = colors;
              _parts = routeParts(route, colors);
            }),
          )
        else
          _Gap(isWaiting, height: 72),
      ],
    );
  }

  Widget _notes(BuildContext context, GivenTour tour, PlannedRoute route) {
    final problem = _details?.problem;
    final notes = notesOn(
      tour,
      route,
      known: _details?.known,
      problem: problem,
    );
    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              notes.join(' '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (problem != null && !_isLoading)
            TextButton(onPressed: _load, child: Text(tr('Nochmal', 'Again'))),
        ],
      ),
    );
  }
}

/// In place of something that is still loading, with its height, or unknown.
class _Gap extends StatelessWidget {
  const _Gap(this.isWaiting, {required this.height});
  final bool isWaiting;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!isWaiting) {
      return Text(
        tr('Für diese Tour nicht bekannt.', 'Not known for this tour.'),
        style: TextStyle(color: scheme.onSurfaceVariant),
      );
    }
    return Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        tr('Wird geladen …', 'Loading …'),
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
    );
  }
}
