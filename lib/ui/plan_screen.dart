import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/user_settings.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/indoor_route.dart';
import '../logic/route_tracker.dart';
import '../models.dart';
import '../services.dart';
import '../services/routing.dart';
import 'chart.dart';
import 'focus_screen.dart';
import 'format.dart';
import 'indoor_loops.dart';
import 'opens_here.dart';
import 'place_search.dart';
import 'ride_map.dart';
import 'ride_screen.dart';
import 'sport_picker.dart';
import 'stat_grid.dart';
import 'tour_finder_screen.dart';
import 'tour_notes.dart';
import 'tour_preview_screen.dart';
import 'trainer_sheet.dart';
import 'way_bar.dart';

/// Plans a bike route from start to destination, or a ride on the smart
/// trainer.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> with OpensHere {
  late final _services = Services.of(context);
  final _map = RideMapController();

  /// Keeps the map when the layout changes.
  final _mapKey = GlobalKey();
  static const _minHeight = 640.0;
  static const _openZoom = 14.0;

  /// Null stands for the current position.
  Place? _start;
  List<Place> _vias = [];
  Place? _destination;

  /// Rides back to the start. [_destination] is not used then.
  bool _roundTrip = false;

  /// The map shows what the user looks for, so it stays there.
  bool _looking = false;
  bool _preferPaths = true;
  late Sport _sport = _services.settings.sport;
  late BikeKind _bike = _services.settings.bike;
  bool _record = true;
  late bool _indoorWanted = _services.settings.indoor;

  /// Indoors the user rides a loop of VeloRoom or a route planned here.
  bool _ownRoute = false;
  IndoorLoop _loop = IndoorLoop.hills;

  /// Nobody hikes on a smart trainer.
  bool get _isIndoor => _indoorWanted && _sport == Sport.cycling;
  PlannedRoute? _route;
  RouteColors _colors = RouteColors.ways;
  List<RoutePart> _parts = const [];
  bool _loading = false;
  String? _problem;

  /// A tour from elsewhere, which takes the place of start and destination.
  GivenTour? _given;

  /// The part and the direction of [_given] that the map shows.
  GivenTour? _variant;
  bool _backwards = false;

  /// Begins the given tour where it comes closest to the user.
  bool _enterNearby = false;

  /// What is known about the given tour besides its line.
  ({double known, String? problem})? _details;

  /// Whether the user moved the map since the given tour was shown on it.
  bool _moved = false;

  /// What the next tap on the map chooses, and what to do with it.
  (String, void Function(Place))? _picking;

  /// Counts requests, so that an old answer never replaces a newer one.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _services.settings.addListener(_onSport);
      _services.again.addListener(_onAgain);
      _onAgain();
      if (_sport == Sport.cycling) unawaited(_services.routing.prepare());
      if (await locate() && !_looking) _map.glide(here!, _openZoom);
    });
  }

  /// Sport and bike are the same here and for recording.
  void _onSport() {
    final UserSettings(:sport, :bike, :indoor) = _services.settings;
    if (indoor != _indoorWanted) {
      setState(() {
        _indoorWanted = indoor;
        // What is planned already is probably what the user wants to ride.
        if (indoor && _route != null) _ownRoute = true;
      });
    }
    final otherBike = sport == Sport.cycling && bike != _bike;
    if (sport == _sport && !otherBike) return;
    setState(() {
      _sport = sport;
      _bike = bike;
    });
    if (_given case final given?) {
      if (given.sport != sport) _follow(given.withSport(sport));
      return;
    }
    // A saved route that was just opened already has this sport.
    if (_route?.sport != sport || otherBike) _calculate();
  }

  @override
  void dispose() {
    _services.settings.removeListener(_onSport);
    _services.again.removeListener(_onAgain);
    super.dispose();
  }

  /// What is still missing for a route, null when it can be calculated.
  String? get _missing => _roundTrip
      ? (_vias.isEmpty
            ? tr(
                'Füge für die Rundtour ein Zwischenziel hinzu.',
                'Add a stop for the round trip.',
              )
            : null)
      : _destination == null
      ? (_vias.isEmpty
            ? tr(
                'Wähle ein Ziel: mit seiner Adresse oder auf der Karte.',
                'Choose a destination: by its address or on the map.',
              )
            : tr('Wähle noch ein Ziel.', 'Choose a destination too.'))
      : null;

  Future<void> _calculate() async {
    if (_missing != null) {
      // Also drops an answer that is still on its way.
      _request++;
      setState(() {
        _loading = false;
        _problem = null;
        _route = null;
      });
      return;
    }
    final request = ++_request;
    setState(() {
      _loading = true;
      _problem = null;
      _route = null;
    });
    String? problem;
    PlannedRoute? route;
    try {
      final start = _start ?? await _currentPlace();
      route = await _services.routing.route(
        start,
        _roundTrip ? start : _destination!,
        preferPaths: _preferPaths,
        vias: _vias,
        sport: _sport,
        bike: _bike,
      );
    } on RoutingException catch (e) {
      problem = e.message;
    }
    if (!mounted || request != _request) return;
    setState(() {
      _loading = false;
      _setRoute(route);
      _problem = problem;
    });
    if (route != null) _show(route);
  }

  void _setRoute(PlannedRoute? route) {
    _route = route;
    _parts = route == null ? const [] : routeParts(route, _colors);
  }

  Future<Place> _currentPlace() async {
    final problem = await _services.location.prepare();
    if (problem != null) throw RoutingException(problem);
    final point = await _services.location.current();
    if (point == null) {
      throw RoutingException(
        tr(
          'Der Standort ist gerade nicht verfügbar.',
          'The location is not available right now.',
        ),
      );
    }
    here = point.position;
    return Place(tr('Mein Standort', 'My location'), point.position);
  }

  void _show(PlannedRoute route) {
    _looking = true;
    // The summary below makes the map smaller, so wait for the new size.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _map.fit(route.points, const EdgeInsets.fromLTRB(40, 56, 40, 40));
    });
  }

  Future<PickedPlace?> _search(
    String title, {
    IconData? extraIcon,
    String? extraLabel,
  }) => Navigator.of(context).push(
    MaterialPageRoute<PickedPlace>(
      builder: (_) => PlaceSearch(
        title: title,
        near: here,
        extraIcon: extraIcon,
        extraLabel: extraLabel,
      ),
    ),
  );

  Future<void> _pickStart() async {
    final picked = await _search(
      'Start',
      extraIcon: Icons.my_location,
      extraLabel: tr('Mein Standort', 'My location'),
    );
    if (picked == null || !mounted) return;
    if (picked.onMap) return _pickByTap('Start', _setStart);
    _setStart(picked.place);
  }

  Future<void> _pickDestination() async {
    final picked = await _search(
      tr('Ziel', 'Destination'),
      extraIcon: Icons.loop,
      extraLabel: tr(
        'Zurück zum Start (Rundtour)',
        'Back to the start (round trip)',
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.onMap) {
      return _pickByTap(tr('Ziel', 'Destination'), _setDestination);
    }
    _setDestination(picked.place);
  }

  Future<void> _pickVia() async {
    final picked = await _search(tr('Zwischenziel', 'Stop'));
    if (picked == null || !mounted) return;
    if (picked.onMap) return _pickByTap(tr('Zwischenziel', 'Stop'), _addVia);
    _addVia(picked.place!);
  }

  void _pickByTap(String title, void Function(Place) use) =>
      setState(() => _picking = (title, use));

  Future<void> _onTap(LatLng position) async {
    final picking = _picking;
    if (picking == null) return;
    setState(() => _picking = null);
    final place = await _services.routing.placeAt(position);
    if (mounted) picking.$2(place);
  }

  void _setStart(Place? place) {
    setState(() => _start = place);
    _placeChanged(place);
  }

  /// Null stands for a round trip.
  void _setDestination(Place? place) {
    setState(() {
      _roundTrip = place == null;
      _destination = place;
    });
    _placeChanged(place);
  }

  void _addVia(Place place) {
    final start = _start?.position ?? here;
    final end = _roundTrip ? start : _destination?.position;
    final index = start == null || end == null
        ? _vias.length
        : bestPosition([
                start,
                for (final v in _vias) v.position,
                end,
              ], place.position) -
              1;
    setState(() => _vias = [..._vias]..insert(index, place));
    _placeChanged(place);
  }

  void _removeVia(int index) {
    setState(() => _vias = [..._vias]..removeAt(index));
    _calculate();
  }

  void _moveVia(int from, int to) {
    setState(() {
      final vias = [..._vias];
      vias.insert(to, vias.removeAt(from));
      _vias = vias;
    });
    _calculate();
  }

  Future<void> _findTour() async {
    final tour = await Navigator.of(context).push(
      MaterialPageRoute<GivenTour>(
        builder: (_) => TourFinderScreen(around: _start),
      ),
    );
    if (tour != null && mounted) await _take(tour);
  }

  /// A finished tour that the user wants to do again.
  void _onAgain() {
    final tour = _services.again.value;
    if (tour == null) return;
    _services.again.value = null;
    _take(tour);
  }

  Future<void> _take(GivenTour tour) async {
    _picking = null;
    _ownRoute = true;
    _backwards = false;
    // A loop can begin anywhere. A long way is hardly ever done as a whole.
    final here = this.here;
    _enterNearby =
        !_isIndoor &&
        here != null &&
        (tour.isLoop
            ? tour.distanceFrom(here) < 2000
            : tour.length > (tour.sport == Sport.hiking ? 30000 : 100000));
    // Its details may be known from the last time. Then it needs no network.
    final saved = _services.library.detailsOf(tour);
    if (saved != null && !_enterNearby) return _openRoute(saved);
    // First, or the change of the sport would look up the tour before.
    _given = tour;
    _services.settings.chooseSport(tour.sport);
    await _follow(tour);
  }

  /// Shows a tour from elsewhere at once and looks up its details after that.
  Future<void> _follow(GivenTour given) async {
    final request = ++_request;
    var tour = _backwards ? given.reversed : given;
    if (here case final here? when _enterNearby) tour = tour.enteredAt(here);
    // The whole tour from a file stays in the library, a part of it or the
    // other direction only when the user saves it.
    final plain = plainRoute(tour, id: tour.fileId);
    setState(() {
      _given = given;
      _variant = tour;
      _sport = given.sport;
      _details = null;
      _problem = null;
      _loading = true;
      _moved = false;
      _setRoute(plain);
    });
    _show(plain);
    final found = await _services.routing.follow(
      tour,
      id: plain.id,
      wanted: () => mounted && request == _request,
    );
    if (found == null) return;
    final (:route, :known, :problem) = found;
    if (problem == null) unawaited(_services.library.keepDetails(route));
    if (!mounted || request != _request) return;
    setState(() {
      _loading = false;
      _details = (known: known, problem: problem);
      if (known > 0) _setRoute(route);
    });
    // The details need room, so the map is smaller now.
    if (!_moved) _show(_route!);
  }

  void _closeGiven() {
    setState(() => _given = null);
    _calculate();
  }

  void _placeChanged(Place? place) {
    _given = null;
    _calculate();
    // Without a route the map shows the new place.
    if (_missing != null && place != null) {
      _looking = true;
      _map.move(place.position, _openZoom);
    }
  }

  Future<void> _pickOnMap(LatLng position) async {
    setState(() => _picking = null);
    final action = await showModalBottomSheet<void Function(Place)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (icon, text, action) in [
              (
                Icons.location_on,
                tr('Als Ziel nehmen', 'Use as destination'),
                _setDestination,
              ),
              (
                Icons.add_location_alt_outlined,
                tr('Als Zwischenziel einfügen', 'Add as a stop'),
                _addVia,
              ),
              (
                Icons.trip_origin,
                tr('Als Start nehmen', 'Use as start'),
                _setStart,
              ),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(text),
                onTap: () => Navigator.pop(context, action),
              ),
          ],
        ),
      ),
    );
    if (action == null) return;
    final place = await _services.routing.placeAt(position);
    if (mounted) action(place);
  }

  void _swap() {
    if (_roundTrip) {
      setState(() => _vias = _vias.reversed.toList());
    } else {
      final destination = _destination;
      // "Current position" makes no sense as a saved destination, so it is
      // replaced by the start of the calculated route.
      final start = _start ?? _route?.start;
      if (destination == null || start == null) return;
      setState(() {
        _start = destination;
        _destination = start;
        _vias = _vias.reversed.toList();
      });
    }
    _calculate();
  }

  /// Connects the smart trainer and rides.
  Future<void> _rideIndoor(IndoorRoute Function() route) async {
    if (_services.recorder.active || _services.navigation.active) {
      return showProblem(
        context,
        tr(
          'Beende zuerst die laufende Tour oder Navigation.',
          'End the running tour or navigation first.',
        ),
      );
    }
    final choice = await showTrainerSheet(context);
    if (choice == null || !mounted) return;
    final problem = await _services.startIndoor(
      route(),
      isTrial: choice == TrainerChoice.trial,
    );
    if (problem != null) unawaited(_services.indoor.trainer.release());
    if (!mounted) return;
    if (problem != null) return showProblem(context, problem);
    await openFocus(context);
  }

  Future<void> _navigate(PlannedRoute route) async {
    if (_services.indoor.active) {
      return showProblem(
        context,
        tr('Beende zuerst die Indoor-Fahrt.', 'End the indoor ride first.'),
      );
    }
    final problem = await _services.navigation.start(route);
    if (!mounted) return;
    if (problem != null) return showProblem(context, problem);
    if (_record && !_services.recorder.active) {
      final recording = await _services.startTour();
      if (!mounted) return;
      if (recording != null) showProblem(context, recording);
    }
    await openFocus(context);
  }

  Future<void> _openSaved() async {
    final route = await showModalBottomSheet<PlannedRoute>(
      context: context,
      showDragHandle: true,
      builder: (_) => _SavedRoutes(_services),
    );
    if (route == null || !mounted) return;
    if (route.isFromFile) return _take(GivenTour.of(route));
    _openRoute(route);
  }

  void _openRoute(PlannedRoute route) {
    _request++;
    _ownRoute = true;
    _picking = null;
    if (route.given) {
      setState(() {
        _given = _variant = GivenTour.of(route);
        _sport = route.sport;
        _backwards = _enterNearby = false;
        _details = null;
        _setRoute(route);
        _loading = false;
        _problem = null;
      });
      _services.settings.chooseSport(route.sport);
      _show(route);
      return;
    }
    setState(() {
      _given = null;
      _start = route.start;
      _roundTrip = route.isRoundTrip;
      _destination = route.isRoundTrip ? null : route.destination;
      _vias = [for (final v in route.vias) v.place];
      _preferPaths = route.preferPaths;
      _setRoute(route);
      _loading = false;
      _problem = null;
    });
    _services.settings.chooseSport(route.sport);
    _show(route);
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    return Scaffold(
      // The keyboard of the search is still closing when this page is back.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(tr('Planen', 'Plan')),
        actions: [
          SportPicker(
            compact: true,
            sport: _sport,
            onChanged: _services.settings.chooseSport,
          ),
          IconButton(
            tooltip: tr('Fertige Touren', 'Ready-made tours'),
            onPressed: _findTour,
            icon: const Icon(Icons.travel_explore),
          ),
          IconButton(
            tooltip: tr('Gespeicherte Routen', 'Saved routes'),
            onPressed: _openSaved,
            icon: const Icon(Icons.bookmarks_outlined),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (_isIndoor && !_ownRoute) return _loops(context);
          final map = RideMap(
            key: _mapKey,
            controller: _map,
            ready: mapReady(context),
            openZoom: _openZoom,
            sport: _sport,
            route: route?.points ?? const [],
            routeParts: route == null ? const [] : _parts,
            drawLines: true,
            start: route?.points.first ?? _start?.position,
            destination: _given == null
                ? _destination?.position
                : route?.points.last,
            vias: [
              if (_given == null)
                for (final v in _vias) v.position,
            ],
            position: here,
            onTap: _onTap,
            onLongPress: _pickOnMap,
            onReady: () {
              if (_route case final route?) {
                _show(route);
              } else if (here case final here? when !_looking) {
                _map.move(here, _openZoom);
              }
            },
            onMoved: () => _looking = _moved = true,
          );
          final pickingMap = Stack(
            children: [
              map,
              if (_picking case (final title, _)?)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 12,
                  child: Center(
                    child: InputChip(
                      avatar: const Icon(Icons.touch_app, size: 18),
                      label: Text(
                        tr(
                          '$title: tippe auf die Karte',
                          '$title: tap the map',
                        ),
                      ),
                      onDeleted: () => setState(() => _picking = null),
                      deleteButtonTooltipMessage: tr('Abbrechen', 'Cancel'),
                    ),
                  ),
                ),
            ],
          );
          final below = [
            if (_loading) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: route != null
                  ? _summary(context, route)
                  : Column(
                      children: [
                        Text(
                          _problem ??
                              _missing ??
                              (_loading
                                  ? tr(
                                      'Route wird berechnet …',
                                      'Finding the route …',
                                    )
                                  : ''),
                          textAlign: TextAlign.center,
                          style: _problem == null
                              ? null
                              : TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                        ),
                        if (_problem == null && _missing != null)
                          TextButton.icon(
                            onPressed: _findTour,
                            icon: const Icon(Icons.travel_explore),
                            label: Text(
                              tr(
                                'Fertige Tour suchen',
                                'Find a ready-made tour',
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ];
          // On a small display the page scrolls, or no map would be left.
          if (constraints.maxHeight < _minHeight) {
            // Not a ListView: that would drop the map when it is out of sight.
            return SingleChildScrollView(
              child: Column(
                children: [
                  _form(context),
                  SizedBox(height: 260, child: pickingMap),
                  ...below,
                ],
              ),
            );
          }
          return Column(
            children: [
              _form(context),
              Expanded(child: pickingMap),
              ...below,
            ],
          );
        },
      ),
    );
  }

  Widget _form(BuildContext context) => Column(
    children: [
      if (_sport == Sport.cycling) _placePicker(context),
      switch (_given) {
        final given? => _givenForm(context, given),
        null => _stopsForm(context),
      },
    ],
  );

  /// Outdoors or on the smart trainer, and there which kind of route.
  Widget _placePicker(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(
      spacing: 8,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: false, label: Text('Outdoor')),
            ButtonSegment(value: true, label: Text('Indoor')),
          ],
          selected: {_isIndoor},
          onSelectionChanged: (v) => _services.settings.chooseIndoor(v.single),
        ),
        if (_isIndoor)
          for (final (own, label) in [
            (false, 'VeloRoom'),
            (true, tr('Eigene Strecke', 'Own route')),
          ])
            ChoiceChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              label: Text(label),
              selected: _ownRoute == own,
              onSelected: (_) => setState(() => _ownRoute = own),
            ),
      ],
    ),
  );

  Widget _loops(BuildContext context) => Column(
    children: [
      _placePicker(context),
      Expanded(
        child: IndoorLoops(
          selected: _loop,
          onChanged: (loop) => setState(() => _loop = loop),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: _indoorButton(() => _loop.route),
      ),
    ],
  );

  Widget _indoorButton(IndoorRoute Function() route) => FilledButton.icon(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
    onPressed: () => _rideIndoor(route),
    icon: const Icon(Icons.pedal_bike),
    label: Text(tr('Indoor-Fahrt starten', 'Start indoor ride')),
  );

  Widget _givenForm(BuildContext context, GivenTour given) {
    final start = _route?.points.first;
    final away = switch (here) {
      final here? when start != null => distanceBetween(here, start),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          leading: Icon(given.isLoop ? Icons.loop : Icons.route),
          title: Text(given.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            away == null || away < 100 || _isIndoor
                ? tr('Fertige Tour', 'Ready-made tour')
                : tr(
                    'Beginnt ${formatDistance(away)} entfernt. '
                        'Die Navigation führt dich hin.',
                    'Starts ${formatDistance(away)} away. The navigation takes you there.',
                  ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: tr('Mehr zur Tour', 'More about the tour'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        TourPreviewScreen(tour: _variant!, route: _route),
                  ),
                ),
                icon: const Icon(Icons.info_outline),
              ),
              IconButton(
                tooltip: tr('Tour schließen', 'Close tour'),
                onPressed: _closeGiven,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 8,
            children: [
              if (!_isIndoor || _enterNearby)
                FilterChip(
                  tooltip: tr(
                    'Beginnt dort, wo die Tour dir am nächsten kommt',
                    'Starts where the tour comes closest to you',
                  ),
                  label: Text(tr('Einstieg in der Nähe', 'Join nearby')),
                  selected: _enterNearby,
                  onSelected: here == null
                      ? null
                      : (value) {
                          _enterNearby = value;
                          _follow(given);
                        },
                ),
              FilterChip(
                label: Text(tr('Andere Richtung', 'Other direction')),
                selected: _backwards,
                onSelected: (value) {
                  _backwards = value;
                  _follow(given);
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// What the user should know about a given tour before the start.
  Widget _givenNotes(BuildContext context, GivenTour given) {
    final route = _route!;
    final details = _details;
    final theme = Theme.of(context);
    final notes = [
      if (_loading)
        tr(
          'Abbiegehinweise und Untergrund werden geladen …',
          'Loading turns and ground …',
        ),
      ...notesOn(
        given,
        route,
        known: details?.known,
        problem: details?.problem,
      ),
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              notes.join(' '),
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (details?.problem != null)
            TextButton(
              onPressed: () => _follow(given),
              child: Text(tr('Nochmal', 'Again')),
            ),
        ],
      ),
    );
  }

  Widget _stopsForm(BuildContext context) => Column(
    children: [
      Row(
        children: [
          Expanded(
            // Many places scroll, so that the map keeps its room.
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.27,
              ),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    _StopTile(
                      leading: const Icon(Icons.trip_origin),
                      label: 'Start',
                      text: _start?.name ?? tr('Mein Standort', 'My location'),
                      onTap: _pickStart,
                    ),
                    ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorderItem: _moveVia,
                      children: [
                        for (final (i, via) in _vias.indexed)
                          _StopTile(
                            key: ObjectKey(via),
                            leading: ViaNumber(i + 1),
                            text: via.name,
                            trailing: [
                              IconButton(
                                tooltip: tr(
                                  'Zwischenziel entfernen',
                                  'Remove stop',
                                ),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _removeVia(i),
                                icon: const Icon(Icons.close, size: 20),
                              ),
                              if (_vias.length > 1)
                                ReorderableDragStartListener(
                                  index: i,
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.drag_handle,
                                      semanticLabel: tr('Verschieben', 'Move'),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                    _StopTile(
                      leading: Icon(
                        _roundTrip ? Icons.loop : Icons.location_on,
                      ),
                      // The long word would not fit in front of the place.
                      label: tr('Ziel', 'End'),
                      text: _roundTrip
                          ? tr('Zurück zum Start', 'Back to the start')
                          : _destination?.name ??
                                tr('Ziel wählen', 'Choose a destination'),
                      onTap: _pickDestination,
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: tr('Richtung umkehren', 'Reverse direction'),
            onPressed: _missing == null ? _swap : null,
            icon: const Icon(Icons.swap_vert),
          ),
          const SizedBox(width: 8),
        ],
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            ActionChip(
              avatar: const Icon(Icons.add),
              label: Text(tr('Zwischenziel', 'Stop')),
              onPressed: _pickVia,
            ),
            const SizedBox(width: 8),
            FilterChip(
              tooltip: _sport.preferLabel,
              label: Text(
                tr('${_sport.waysLabel} zuerst', '${_sport.waysLabel} first'),
              ),
              selected: _preferPaths,
              onSelected: (value) {
                setState(() => _preferPaths = value);
                _calculate();
              },
            ),
            // Decides which ground is fine.
            if (_sport == Sport.cycling)
              BikePicker(bike: _bike, onChanged: _services.settings.chooseBike),
          ],
        ),
      ),
    ],
  );

  Widget _summary(BuildContext context, PlannedRoute route) => Column(
    children: [
      StatGrid([
        Stat(
          tr('Strecke', 'Distance'),
          formatDistance(route.distance),
          icon: Icons.route,
        ),
        Stat(
          tr('Dauer', 'Duration'),
          formatRoughDuration(route.duration),
          icon: Icons.timer_outlined,
        ),
        Stat(
          tr('Anstieg', 'Ascent'),
          // The bare line of a tour does not tell.
          route.given && route.ascent == 0 && route.sections.isEmpty
              ? '–'
              : '${route.ascent.round()} m',
          icon: Icons.landscape,
          color: ChartColors.elevation(context),
        ),
        // Routes saved by older versions know only these shares.
        if (route.sections.isEmpty && !route.given) ...[
          Stat(
            route.sport.pathLabel,
            formatPercent('${(route.pathShare * 100).round()}'),
          ),
          Stat(
            tr('Hauptstraße', 'Main road'),
            formatPercent('${(route.busyShare * 100).round()}'),
          ),
        ],
      ]),
      const SizedBox(height: 4),
      WayBar(
        route,
        colors: _colors,
        onChanged: (colors) => setState(() {
          _colors = colors;
          _parts = routeParts(route, colors);
        }),
      ),
      if (_given case final given?) _givenNotes(context, given),
      if (_isIndoor)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: route.heights.nonNulls.length < 2
              ? Text(
                  tr(
                    'Die Höhen dieser Strecke sind unbekannt. Auf der Rolle '
                        'ist sie flach.',
                    'The heights of this route are unknown. On the trainer it '
                        'is flat.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                )
              : null,
        )
      else
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(tr('Tour dabei aufzeichnen', 'Record the tour as well')),
          value: _record,
          onChanged: (value) => setState(() => _record = value!),
        ),
      Row(
        children: [
          Expanded(
            child: _isIndoor
                ? _indoorButton(() => IndoorRoute.of(route))
                : FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: () => _navigate(route),
                    icon: const Icon(Icons.navigation),
                    label: Text(tr('Navigation starten', 'Start navigation')),
                  ),
          ),
          const SizedBox(width: 12),
          ListenableBuilder(
            listenable: _services.library,
            builder: (context, _) {
              final saved = _services.library.routes.any(
                (r) => r.id == route.id,
              );
              return OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                // The details of a given tour belong to it.
                onPressed: saved || _loading
                    ? null
                    : () => _services.library.saveRoute(route),
                child: Text(
                  saved ? tr('Gespeichert', 'Saved') : tr('Speichern', 'Save'),
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}

/// One line for start, destination or a place in between.
class _StopTile extends StatelessWidget {
  const _StopTile({
    super.key,
    required this.leading,
    required this.text,
    this.label,
    this.onTap,
    this.trailing = const [],
  });
  final Widget leading;
  final String text;
  final String? label;
  final VoidCallback? onTap;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Row(
            children: [
              SizedBox(width: 28, child: Center(child: leading)),
              const SizedBox(width: 12),
              if (label case final label?)
                SizedBox(
                  width: 44,
                  child: Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
              ...trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedRoutes extends StatelessWidget {
  const _SavedRoutes(this.services);
  final AppServices services;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListenableBuilder(
      listenable: services.library,
      builder: (context, _) {
        final routes = services.library.routes;
        if (routes.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              tr('Noch keine gespeicherten Routen.', 'No saved routes yet.'),
            ),
          );
        }
        return ListView(
          shrinkWrap: true,
          children: [
            for (final route in routes)
              ListTile(
                leading: Icon(sportIcon(route.sport)),
                title: Text(route.name),
                subtitle: Text(
                  [
                    formatDistance(route.distance),
                    if (!route.given || route.sections.isNotEmpty)
                      '${(route.pathShare * 100).round()} % '
                          '${route.sport.pathLabel}',
                    if (route.isFromFile) tr('aus GPX-Datei', 'from GPX file'),
                  ].join(', '),
                ),
                onTap: () => Navigator.pop(context, route),
                trailing: IconButton(
                  tooltip: tr('Route löschen', 'Delete route'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => services.library.deleteRoute(route.id),
                ),
              ),
          ],
        );
      },
    ),
  );
}
