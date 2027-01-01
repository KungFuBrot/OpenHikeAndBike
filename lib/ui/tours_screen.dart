import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/analysis.dart';
import '../models.dart';
import '../services.dart';
import 'export_sheet.dart';
import 'format.dart';
import 'motion.dart';
import 'ride_screen.dart';
import 'route_thumbnail.dart';
import 'sport_picker.dart';
import 'tour_screen.dart';
import 'visible_builder.dart';

/// All saved tours, with import and export.
class ToursScreen extends StatefulWidget {
  const ToursScreen({super.key});

  @override
  State<ToursScreen> createState() => _ToursScreenState();
}

class _ToursScreenState extends State<ToursScreen> {
  bool _onlyFavorites = false;

  Future<void> _import(BuildContext context) async {
    final services = Services.of(context);
    final library = services.library;
    // Android does not know the GPX type, so all files are offered.
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    var added = 0;
    var skipped = 0;
    var routes = 0;
    final problems = <String>[];
    for (final file in files) {
      try {
        final result = await library.importFile(
          await file.readAsBytes(),
          file.name,
          sport: services.settings.sport,
        );
        added += result.added;
        skipped += result.skipped;
        routes += result.routes;
        if (result.weights.isNotEmpty) {
          await services.settings.addWeights(result.weights);
        }
      } on FormatException catch (e) {
        problems.add('${file.name}: ${e.message}');
      } catch (_) {
        problems.add(
          tr(
            '${file.name}: Die Datei ist nicht lesbar.',
            '${file.name}: The file cannot be read.',
          ),
        );
      }
    }
    // Files know nothing about the bike.
    await library.completeSummaries(services.settings.bike);
    if (!context.mounted) return;
    showProblem(
      context,
      [
        if (added > 0)
          added == 1
              ? tr('1 Tour importiert.', '1 tour imported.')
              : tr('$added Touren importiert.', '$added tours imported.'),
        if (skipped > 0)
          tr('$skipped schon vorhanden.', '$skipped already there.'),
        if (routes > 0)
          tr(
            '${routes == 1 ? '1 Tour' : '$routes Touren'} ohne Zeiten: zum '
                'Nachfahren unter „Planen“, „Fertige Touren“.',
            '${routes == 1 ? '1 tour' : '$routes tours'} without times: to '
                'follow under “Plan”, “Find a tour”.',
          ),
        ...problems,
      ].join(' '),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = Services.of(context).library;
    return VisibleBuilder(
      listenable: library,
      builder: (context) => Scaffold(
        appBar: AppBar(
          title: Text(tr('Touren', 'Tours')),
          actions: [
            IconButton(
              tooltip: tr('Touren importieren', 'Import tours'),
              onPressed: () => _import(context),
              icon: const Icon(Icons.file_open_outlined),
            ),
            IconButton(
              tooltip: tr('Alle exportieren', 'Export all'),
              onPressed: library.tours.isEmpty
                  ? null
                  : () => showExportSheet(context, [
                      for (final t in library.tours) t.id,
                    ], all: true),
              icon: const Icon(Icons.ios_share),
            ),
          ],
        ),
        body: library.tours.isEmpty
            ? Center(
                child: Entrance(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.route,
                          size: 72,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          tr(
                            'Noch keine Touren. Starte eine unter „Unterwegs“ '
                                'oder importiere eine GPX-Datei.',
                            'No tours yet. Start one under “Record” or import a GPX file.',
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : _list(library.tours),
      ),
    );
  }

  Widget _list(List<Tour> tours) {
    final favorites = [
      for (final t in tours)
        if (t.favorite) t,
    ];
    // The last one may have lost its star in the meantime.
    final filtered = _onlyFavorites && favorites.isNotEmpty;
    return Column(
      children: [
        if (favorites.isNotEmpty)
          _FavoriteFilter(
            favorites.length,
            on: filtered,
            onChanged: (on) => setState(() => _onlyFavorites = on),
          ),
        Expanded(child: _byMonth(filtered ? favorites : tours)),
      ],
    );
  }
}

/// Turns the list into one of favourites, or back.
class _FavoriteFilter extends StatelessWidget {
  const _FavoriteFilter(
    this.count, {
    required this.on,
    required this.onChanged,
  });
  final int count;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Align(
      alignment: Alignment.centerLeft,
      child: FilterChip(
        avatar: on ? null : const Icon(Icons.star, size: 18),
        label: Text(tr('Favoriten ($count)', 'Favourites ($count)')),
        selected: on,
        onSelected: onChanged,
      ),
    ),
  );
}

/// The tours under the name of their month, with its kilometres.
Widget _byMonth(List<Tour> tours) {
  final rows = <Widget>[];
  DateTime? month;
  for (final tour in tours) {
    final start = DateTime(tour.start.year, tour.start.month);
    if (start != month) {
      month = start;
      rows.add(
        _MonthTitle(start, [
          for (final t in tours)
            if (t.start.year == start.year && t.start.month == start.month) t,
        ]),
      );
    }
    rows.add(
      Entrance(
        key: ValueKey(tour.id),
        index: rows.length,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _TourCard(tour),
        ),
      ),
    );
  }
  return ListView.builder(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    itemCount: rows.length,
    itemBuilder: (_, i) => rows[i],
  );
}

class _MonthTitle extends StatelessWidget {
  const _MonthTitle(this.month, this.tours);
  final DateTime month;
  final List<Tour> tours;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metres = tours.fold(0.0, (sum, t) => sum + t.distance);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              Period(PeriodKind.month, month, month).label,
              style: theme.textTheme.titleSmall,
            ),
          ),
          Text(
            '${tours.length == 1 ? tr('1 Tour', '1 tour') : tr('${tours.length} Touren', '${tours.length} tours')}, '
            '${formatKilometres(metres)}',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _TourCard extends StatelessWidget {
  const _TourCard(this.tour);
  final Tour tour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final heart = tour.averageHeartRate;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => TourScreen(tour.id))),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              RouteThumbnail(
                tour.outline ?? const [],
                fallback: sportIcon(tour.sport),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tour.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      [
                        if (tour.indoor) 'Indoor',
                        tr(
                          '${formatDate(tour.start)}, ${formatTime(tour.start)} Uhr',
                          '${formatDate(tour.start)}, ${formatTime(tour.start)}',
                        ),
                      ].join('  ·  '),
                      style: faint,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        formatDistance(tour.distance),
                        formatDuration(tour.duration),
                        if (heart != null)
                          tr('Ø ${heart.round()} bpm', '${heart.round()} bpm'),
                      ].join('  ·  '),
                    ),
                    if (tour.note.isNotEmpty)
                      Text(
                        tour.note.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: faint,
                      ),
                  ],
                ),
              ),
              if (tour.favorite)
                Icon(
                  Icons.star,
                  size: 20,
                  color: theme.colorScheme.tertiary,
                  semanticLabel: tr('Favorit', 'Favourite'),
                ),
              const SizedBox(width: 4),
              Icon(sportIcon(tour.sport), color: theme.colorScheme.primary),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}
