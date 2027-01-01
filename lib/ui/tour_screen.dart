import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/given_tour.dart';
import '../logic/indoor_route.dart';
import '../logic/tour_view.dart';
import '../models.dart';
import '../services.dart';
import 'chart.dart';
import 'cockpit.dart';
import 'export_sheet.dart';
import 'format.dart';
import 'heart_colors.dart';
import 'motion.dart';
import 'ride_map.dart';
import 'ride_screen.dart';
import 'route_thumbnail.dart';
import 'section_card.dart';
import 'settings_screen.dart';
import 'sport_picker.dart';
import 'stat_grid.dart';
import 'tour_insights.dart';
import 'zone_bars.dart';

/// One saved tour: map, numbers and charts.
class TourScreen extends StatefulWidget {
  const TourScreen(this.id, {super.key});
  final String id;

  @override
  State<TourScreen> createState() => _TourScreenState();
}

class _TourScreenState extends State<TourScreen> {
  late final _library = Services.of(context).library;
  late final _settings = Services.of(context).settings;
  late final _live = Services.of(context).live;
  TourData? _data;
  TourView? _view;

  /// The way, to do the tour again.
  GivenTour? _way;
  bool _missing = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _settings.addListener(_calculate);
      _load();
    });
  }

  @override
  void dispose() {
    _settings.removeListener(_calculate);
    super.dispose();
  }

  /// Prepares what the page shows. Also after a change of the body data.
  Future<void> _calculate() async {
    final data = _data;
    if (data == null) return;
    final view = await calculateTourView(data, _settings.bodyFor(data.tour));
    // Newer data may have come in the meantime.
    if (mounted && identical(data, _data)) setState(() => _view = view);
  }

  Future<void> _load() async {
    final data = await _library.load(widget.id);
    if (!mounted) return;
    _data = data;
    if (data == null) return setState(() => _missing = true);
    // A loop of VeloRoom lies nowhere, so it cannot be planned again.
    _way = isNowhere(data.tour) ? null : GivenTour.repeat(data);
    await _calculate();
  }

  Future<void> _refreshHealth() async {
    setState(() => _reading = true);
    final before = _data?.health.length ?? 0;
    final data = await _library.refreshHealth(widget.id);
    if (!mounted) return;
    setState(() => _reading = false);
    if (data != null) {
      _data = data;
      await _calculate();
      if (!mounted) return;
    }
    showProblem(
      context,
      data == null
          ? tr(
              'Health Connect ist nicht verfügbar. Prüfe den Zugriff unter „Live“.',
              'Health Connect is not available. Check the access under “Live”.',
            )
          : data.health.length > before
          ? tr('Gesundheitsdaten ergänzt.', 'Health data added.')
          : tr(
              'Health Connect hat noch keine neuen Daten für diese Zeit.',
              'Health Connect has no new data for this time yet.',
            ),
    );
  }

  Future<void> _rename(Tour tour) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) =>
          _TextDialog(tr('Tour umbenennen', 'Rename tour'), tour.name),
    );
    if (name == null || name.isEmpty) return;
    await _library.rename(tour, name);
    await _load();
  }

  Future<void> _changeSport(Sport sport) async {
    await _library.changeSport(widget.id, sport);
    // A former hike has no bike yet.
    await _library.completeSummaries(_settings.bike);
    await _load();
  }

  Future<void> _changeBike(Tour tour) async {
    final bike = await showDialog<BikeKind>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Womit bist du gefahren?', 'Which bike did you ride?')),
        children: [
          for (final kind in BikeKind.values)
            ListTile(
              leading: Icon(kind == tour.bike ? Icons.check : null),
              title: Text(kind.label),
              onTap: () => Navigator.pop(context, kind),
            ),
        ],
      ),
    );
    if (bike == null) return;
    await _library.changeBike(tour, bike);
    await _load();
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Tour löschen?', 'Delete tour?')),
        content: Text(
          tr(
            'Strecke und Gesundheitsdaten gehen verloren.',
            'Its route and health data will be lost.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Löschen', 'Delete')),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _library.delete(widget.id);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    if (view == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _missing
              ? Text(
                  tr(
                    'Diese Tour gibt es nicht mehr.',
                    'This tour does not exist any more.',
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final tour = view.tour;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Auswertung', 'Summary')),
        actions: [
          IconButton(
            tooltip: tour.favorite
                ? tr('Kein Favorit mehr', 'Remove from favourites')
                : tr('Als Favorit merken', 'Add to favourites'),
            onPressed: () async {
              await _library.setFavorite(tour, !tour.favorite);
              await _load();
            },
            icon: Icon(tour.favorite ? Icons.star : Icons.star_border),
          ),
          IconButton(
            tooltip: tr('Exportieren', 'Export'),
            onPressed: () => showExportSheet(context, [tour.id]),
            icon: const Icon(Icons.ios_share),
          ),
          PopupMenuButton<VoidCallback>(
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              if (view.heart.length > 1 && _live.connected)
                PopupMenuItem(
                  value: _refreshHealth,
                  child: Text(
                    tr('Gesundheitsdaten nachladen', 'Load health data'),
                  ),
                ),
              PopupMenuItem(
                value: () => _rename(tour),
                child: Text(tr('Umbenennen', 'Rename')),
              ),
              if (tour.sport == Sport.cycling && !tour.indoor)
                PopupMenuItem(
                  value: () => _changeBike(tour),
                  child: Text(tr('Fahrrad ändern', 'Change bike')),
                ),
              for (final sport in Sport.values)
                if (sport != tour.sport && !tour.indoor)
                  PopupMenuItem(
                    value: () => _changeSport(sport),
                    child: Text(
                      tr(
                        'In ${sport.tourLabel} ändern',
                        'Change to ${sport.tourLabel.toLowerCase()}',
                      ),
                    ),
                  ),
              PopupMenuItem(
                value: _delete,
                child: Text(tr('Löschen', 'Delete')),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        children: [
          if (view.line.length > 1 && !isNowhere(tour))
            SizedBox(
              height: 260,
              child: RideMap(
                sport: tour.sport,
                track: view.line,
                trackBreaks: view.breaks,
                drawLines: true,
                start: view.line.first,
                destination: view.line.last,
                fit: view.line,
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Headline(tour),
                const SizedBox(height: 12),
                _Insights(
                  insightsOf(
                    tour,
                    _library.tours,
                    maxHeartRate: _settings.maxHeartRate,
                  ),
                ),
                if (_way case final way?) _again(way, tour),
                _note(tour),
                ..._sections(context, view),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(Tour tour) => tour.note.isEmpty
      ? Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _editNote(tour),
            icon: const Icon(Icons.edit_note),
            label: Text(tr('Notiz hinzufügen', 'Add a note')),
          ),
        )
      : SectionCard(
          title: tr('Notiz', 'Note'),
          action: IconButton(
            tooltip: tr('Notiz ändern', 'Change note'),
            visualDensity: VisualDensity.compact,
            onPressed: () => _editNote(tour),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
          children: [Text(tour.note)],
        );

  Future<void> _editNote(Tour tour) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        tr('Notiz zur Tour', 'Note on the tour'),
        tour.note,
        lines: 5,
      ),
    );
    if (note == null) return;
    await _library.setNote(tour, note);
    await _load();
  }

  /// Opens the way of this tour on the planning page.
  Widget _again(GivenTour way, Tour tour) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FilledButton.tonalIcon(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: () {
        if (tour.sport == Sport.cycling) _settings.chooseIndoor(tour.indoor);
        Services.of(context).again.value = way;
      },
      icon: const Icon(Icons.replay),
      label: Text(switch (way.sport) {
        Sport.cycling => tr('Noch einmal fahren', 'Ride it again'),
        Sport.hiking => tr('Noch einmal wandern', 'Hike it again'),
      }),
    ),
  );

  List<Widget> _sections(BuildContext context, TourView view) {
    final tour = view.tour;
    final energy = _settings.energyOf(tour);
    final maximum = _settings.maxHeartRate;
    final hasHeart = view.heart.length > 1;
    Widget chart(
      String title,
      List<ChartPoint> points,
      Color color,
      String unit, {
      String Function(double) formatX = _time,
      double maxGap = 90,
      Color Function(double)? colorAt,
    }) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LineChart(
        label: title,
        points: points,
        color: color,
        colorAt: colorAt,
        formatX: formatX,
        maxGap: maxGap,
        formatY: (y) => '${y.round()} $unit',
      ),
    );

    return [
      SectionCard(
        title: tr('Tempo', 'Speed'),
        icon: Icons.speed,
        color: ChartColors.speed(context),
        children: [
          StatGrid([
            Stat(
              tr('In Bewegung', 'Moving'),
              formatDuration(tour.moving),
              icon: Icons.timer_outlined,
            ),
            if (tour.paused > Duration.zero)
              Stat(
                tr('Pausen', 'Pauses'),
                formatDuration(tour.paused),
                icon: Icons.pause,
              ),
            if (tour.maxSpeed case final v? when v > 0)
              Stat(
                tr('Max. Tempo', 'Max. speed'),
                formatSpeed(v),
                icon: Icons.keyboard_double_arrow_up,
                color: ChartColors.speed(context),
              ),
            if (view.steps case final n?)
              Stat(
                tr('Schritte', 'Steps'),
                formatNumber(n),
                icon: Icons.directions_walk,
                color: ChartColors.elevation(context),
              ),
          ]),
          if (view.speed.length > 1)
            chart(
              tr('Tempo', 'Speed'),
              view.speed,
              ChartColors.speed(context),
              'km/h',
            ),
        ],
      ),
      SectionCard(
        title: tr('Puls und Energie', 'Heart rate and energy'),
        icon: Icons.favorite,
        color: ChartColors.heartRate(context),
        children: [
          StatGrid([
            if (tour.averageHeartRate case final h?)
              Stat(
                tr('Ø Puls', 'Avg. heart rate'),
                '${h.round()} bpm',
                icon: Icons.favorite,
                color: heartColor(h, maximum),
              ),
            if (tour.maxHeartRate case final h?)
              Stat(
                tr('Max. Puls', 'Max. heart rate'),
                '${h.round()} bpm',
                icon: Icons.favorite,
                color: heartColor(h, maximum),
              ),
            if (energy != null)
              Stat(
                tr('Energie', 'Energy'),
                formatEnergy(energy),
                icon: Icons.local_fire_department,
                color: ChartColors.power(context),
              ),
            if (view.oxygen case final o?)
              Stat(
                tr('Sauerstoff', 'Oxygen'),
                formatPercent(formatNumber(o)),
                icon: Icons.water_drop,
                color: ChartColors.speed(context),
              ),
          ]),
          if (hasHeart) ...[
            chart(
              tr('Puls', 'Heart rate'),
              view.heart,
              ChartColors.heartRate(context),
              'bpm',
              colorAt: (y) => heartColor(y, maximum),
            ),
            const SizedBox(height: 16),
            ZoneBars(tour.heartSeconds ?? const {}),
          ] else if (!_live.connected)
            Text(
              tr(
                'Ohne Puls aufgezeichnet. Es ist kein Fitness-Tracker '
                    'verbunden, der ihn nachliefert.',
                'Recorded without a heart rate. No fitness tracker is '
                    'connected that could add it.',
              ),
            )
          else ...[
            Text(
              tr(
                'Noch kein Puls. Wenn dein Tracker ihn gemessen hat, kommt er '
                    'nach dem Synchronisieren von selbst dazu.',
                'No heart rate yet. If your tracker has measured it, it is '
                    'added by itself after the next sync.',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _reading ? null : _refreshHealth,
              icon: const Icon(Icons.sync),
              label: Text(
                _reading
                    ? tr('Wird gelesen …', 'Reading …')
                    : tr('Gesundheitsdaten nachladen', 'Load health data'),
              ),
            ),
          ],
          if (_settings.weight == null)
            TextButton(
              onPressed: () => openSettings(context),
              child: Text(
                tr(
                  'Gewicht eintragen für Kalorien und Leistung',
                  'Enter your weight for calories and power',
                ),
              ),
            ),
        ],
      ),
      if (view.elevation.length > 1)
        SectionCard(
          title: tr('Höhe', 'Elevation'),
          icon: Icons.landscape,
          color: ChartColors.elevation(context),
          children: [
            StatGrid([
              Stat(
                tr('Anstieg', 'Ascent'),
                '${tour.ascent.round()} m',
                icon: Icons.north_east,
                color: ChartColors.elevation(context),
              ),
              Stat(
                tr('Abstieg', 'Descent'),
                '${view.descent.round()} m',
                icon: Icons.south_east,
                color: ChartColors.elevation(context),
              ),
              if (view.highest case final top?)
                Stat(
                  tr('Höchster Punkt', 'Highest point'),
                  '${top.round()} m',
                  icon: Icons.flag,
                  color: ChartColors.elevation(context),
                ),
            ]),
            chart(
              tr('Höhenprofil', 'Elevation profile'),
              view.elevation,
              ChartColors.elevation(context),
              'm',
              formatX: formatDistance,
              maxGap: double.infinity,
            ),
          ],
        ),
      if (view.power.length > 1)
        SectionCard(
          title: view.maxPower == null
              ? tr('Leistung, grob geschätzt', 'Power, roughly estimated')
              : tr('Leistung', 'Power'),
          icon: Icons.bolt,
          color: ChartColors.power(context),
          children: [
            if (view.averagePower case final p?)
              StatGrid([
                Stat(
                  tr('Ø Leistung', 'Avg. power'),
                  view.maxPower == null ? formatPower(p) : '${p.round()} W',
                  icon: Icons.bolt,
                  color: ChartColors.power(context),
                ),
                if (view.maxPower case final top?)
                  Stat(
                    tr('Max. Leistung', 'Max. power'),
                    '${top.round()} W',
                    icon: Icons.keyboard_double_arrow_up,
                    color: ChartColors.power(context),
                  ),
              ]),
            chart(
              tr('Leistung', 'Power'),
              view.power,
              ChartColors.power(context),
              'W',
              maxGap: 150,
            ),
          ],
        ),
    ];
  }

  static String _time(double x) => formatDuration(Duration(seconds: x.round()));
}

/// The tour in its three most important numbers, in front of the shape of its
/// way.
class _Headline extends StatelessWidget {
  const _Headline(this.tour);
  final Tour tour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final (:colors, :ink) = accentOf(theme.colorScheme);
    final soft = ink.withValues(alpha: 0.85);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Stack(
        children: [
          Positioned(
            top: 4,
            bottom: 4,
            right: 0,
            width: 170,
            child: ExcludeSemantics(
              child: RouteShape(
                tour.outline ?? const [],
                color: ink.withValues(alpha: 0.18),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 10,
                  children: [
                    Icon(sportIcon(tour.sport), color: ink),
                    Expanded(
                      child: Text(
                        tour.name,
                        style: text.titleLarge?.copyWith(color: ink),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    tr(
                      '${formatDate(tour.start)}, ${formatTime(tour.start)} Uhr',
                      '${formatDate(tour.start)}, ${formatTime(tour.start)}',
                    ),
                    if (tour.bike case final bike?) bike.label,
                    if (tour.indoor) 'Indoor',
                  ].join('  ·  '),
                  style: text.bodyMedium?.copyWith(color: soft),
                ),
                const SizedBox(height: 12),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: CountUp(
                    tour.distance,
                    format: formatDistance,
                    style: text.displayMedium?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  spacing: 12,
                  children: [
                    for (final (label, value) in [
                      (tr('Zeit', 'Time'), formatDuration(tour.duration)),
                      (
                        tr('Ø Tempo', 'Avg. speed'),
                        formatSpeed(tour.averageSpeed),
                      ),
                      if (tour.ascent >= 1)
                        (tr('Anstieg', 'Ascent'), '${tour.ascent.round()} m'),
                    ])
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(color: soft),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                value,
                                style: text.titleLarge?.copyWith(color: ink),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What stands out about the tour.
class _Insights extends StatelessWidget {
  const _Insights(this.insights);
  final List<Insight> insights;

  @override
  Widget build(BuildContext context) {
    if (insights.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            children: [
              for (final (icon, text) in insights)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(icon, color: scheme.onPrimaryContainer),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          text,
                          style: TextStyle(color: scheme.onPrimaryContainer),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextDialog extends StatefulWidget {
  const _TextDialog(this.title, this.text, {this.lines = 1});
  final String title;
  final String text;
  final int lines;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      minLines: widget.lines,
      maxLines: widget.lines == 1 ? 1 : 8,
      textCapitalization: TextCapitalization.sentences,
      onSubmitted: widget.lines == 1 ? (_) => _done() : null,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Abbrechen', 'Cancel')),
      ),
      FilledButton(onPressed: _done, child: Text(tr('Speichern', 'Save'))),
    ],
  );
}
