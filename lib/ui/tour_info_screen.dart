import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/surroundings.dart';
import '../models.dart';
import '../services.dart';
import 'format.dart';
import 'photo_screen.dart';
import 'route_thumbnail.dart';
import 'sport_picker.dart';

/// Texts and pictures of a signposted way.
class TourInfoScreen extends StatefulWidget {
  const TourInfoScreen(this.tour, {super.key});
  final GivenTour tour;

  @override
  State<TourInfoScreen> createState() => _TourInfoScreenState();
}

class _TourInfoScreenState extends State<TourInfoScreen> {
  late final _services = Services.of(context);
  late final WayFacts _facts = widget.tour.facts!;
  Article? _article;
  Surroundings? _surroundings;

  /// Texts and pictures are still on their way, or did not come.
  bool _isLoading = true;
  bool _isIncomplete = false;

  bool _showsAllText = false;
  bool _showsAllSights = false;
  static const _fewSights = 5;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _isIncomplete = false;
    });
    await _loadArticle();
    if (mounted) await _loadSurroundings();
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _loadArticle() async {
    try {
      final article = await _services.guide.aboutWay(
        _facts,
        wanted: () => mounted,
      );
      if (mounted) setState(() => _article = article);
    } catch (_) {
      _isIncomplete = true;
    }
  }

  Future<void> _loadSurroundings() async {
    try {
      final found = await _services.guide.along(
        widget.tour.points,
        _facts,
        first: {?_facts.picture, ?_article?.picture}.toList(),
        onSights: (sights) {
          if (mounted) {
            setState(() => _surroundings = Surroundings(sights: sights));
          }
        },
        wanted: () => mounted,
      );
      if (!mounted) return;
      setState(() => _surroundings = found);
      // One of the articles beside the way can be about the way itself.
      if (_article != null) return;
      final own = found.sights
          .where((s) => isAbout(s.title, _name))
          .firstOrNull;
      if (own == null) return;
      final article = await _services.guide.article(
        own.title,
        wanted: () => mounted,
      );
      if (mounted) setState(() => _article = article);
    } catch (_) {
      _isIncomplete = true;
    }
  }

  String get _name => widget.tour.name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final photos = _surroundings?.photos ?? const <Photo>[];
    final sights = [
      for (final s in _surroundings?.sights ?? const <Sight>[])
        if (s.title != _article?.title) s,
    ];
    final isEmpty =
        _facts.text.isEmpty &&
        _facts.sign.isEmpty &&
        _article == null &&
        photos.isEmpty &&
        sights.isEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Infos und Bilder', 'Info and pictures'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            if (photos.isNotEmpty)
              _Strip(photos)
            else if (_isLoading)
              // Keeps the room, or the page would jump under the finger.
              Container(
                height: _Strip.height,
                color: theme.colorScheme.surfaceContainerHighest,
                child: Icon(
                  Icons.photo_library_outlined,
                  size: 48,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            _header(context),
            ..._about(context),
            if (sights.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                child: Text(
                  tr('Am Weg', 'Along the way'),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              for (final sight
                  in _showsAllSights ? sights : sights.take(_fewSights))
                _SightTile(sight, isLong: widget.tour.length > 3000),
              if (!_showsAllSights && sights.length > _fewSights)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _showsAllSights = true),
                      child: Text(
                        tr(
                          'Alle ${sights.length} anzeigen',
                          'Show all ${sights.length}',
                        ),
                      ),
                    ),
                  ),
                ),
            ],
            if (_isLoading)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  spacing: 12,
                  children: [
                    const CircularProgressIndicator(),
                    Text(
                      tr(
                        'Infos und Bilder werden geladen …',
                        'Loading info and pictures …',
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              )
            else if (_isIncomplete)
              _Hint(
                tr(
                  'Wikipedia ist gerade nicht erreichbar. '
                      'Deshalb fehlen Infos und Bilder.',
                  'Wikipedia cannot be reached right now. That is why info and '
                      'pictures are missing.',
                ),
                onAgain: _load,
              )
            else if (isEmpty)
              _Hint(
                tr(
                  'Zu diesem Weg ist nichts bekannt außer der Strecke.',
                  'Nothing is known about this route apart from its line.',
                ),
              ),
            _sources(context, sights.isNotEmpty),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final tour = widget.tour;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(
        spacing: 16,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RouteThumbnail(outline(tour.points), fallback: sportIcon(tour.sport)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(_name, style: theme.textTheme.titleLarge),
                Text(
                  [
                    formatDistance(tour.length),
                    if (tour.isLoop) tr('Rundtour', 'Round trip'),
                  ].join('  ·  '),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What the map and Wikipedia say about the way.
  List<Widget> _about(BuildContext context) {
    final article = _article;
    final theme = Theme.of(context);
    return [
      if (_facts.text.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(_facts.text),
        ),
      if (article != null)
        InkWell(
          onTap: () => setState(() => _showsAllText = !_showsAllText),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  article.text,
                  maxLines: _showsAllText ? null : 6,
                  overflow: _showsAllText ? null : TextOverflow.ellipsis,
                ),
                Icon(
                  _showsAllText ? Icons.expand_less : Icons.expand_more,
                  semanticLabel: _showsAllText
                      ? tr('Weniger anzeigen', 'Show less')
                      : tr('Ganzen Text anzeigen', 'Show the whole text'),
                  color: theme.colorScheme.primary,
                ),
              ],
            ),
          ),
        ),
      if (_facts.sign.isNotEmpty)
        ListTile(
          leading: const Icon(Icons.signpost_outlined),
          title: Text(tr('Wegzeichen', 'Waymarks')),
          subtitle: Text(_facts.sign),
        ),
      if (article != null)
        ListTile(
          leading: const Icon(Icons.article_outlined),
          title: Text(tr('Artikel auf Wikipedia', 'Article on Wikipedia')),
          trailing: const Icon(Icons.open_in_new, size: 20),
          onTap: () => openPage(context, article.url),
        ),
      if (_facts.website case final url?)
        ListTile(
          leading: const Icon(Icons.public),
          title: Text(tr('Website zum Weg', 'Website of the route')),
          subtitle: Text(url.host.replaceFirst('www.', '')),
          trailing: const Icon(Icons.open_in_new, size: 20),
          onTap: () => openPage(context, url),
        ),
    ];
  }

  Widget _sources(BuildContext context, bool hasSights) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
    child: Text(
      [
        tr('Weg: $mapAttribution', 'Route: $mapAttribution'),
        if (_article != null || hasSights)
          tr(
            'Texte: Wikipedia, CC BY-SA 4.0',
            'Texts: Wikipedia, CC BY-SA 4.0',
          ),
        if (_surroundings?.photos.isNotEmpty ?? false)
          tr(
            'Fotos: Wikimedia Commons. Tippe auf ein Foto für Urheber und Lizenz.',
            'Photos: Wikimedia Commons. Tap a photo for its author and licence.',
          ),
      ].join('\n'),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

/// Pictures side by side.
class _Strip extends StatelessWidget {
  const _Strip(this.photos);
  final List<Photo> photos;
  static const height = 200.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: photos.length,
      separatorBuilder: (_, _) => const SizedBox(width: 4),
      itemBuilder: (context, i) {
        final photo = photos[i];
        final shape = photo.height == 0 ? 1.5 : photo.width / photo.height;
        final width = height * shape.clamp(0.7, 1.6);
        return GestureDetector(
          onTap: () => _open(context, photos, i),
          child: PhotoView(photo, width: width, height: height),
        );
      },
    ),
  );
}

void _open(BuildContext context, List<Photo> photos, int first) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoScreen(photos, first: first),
      ),
    );

class _Hint extends StatelessWidget {
  const _Hint(this.text, {this.onAgain});
  final String text;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      spacing: 12,
      children: [
        Text(text, textAlign: TextAlign.center),
        if (onAgain != null)
          OutlinedButton(
            onPressed: onAgain,
            child: Text(tr('Noch einmal versuchen', 'Try again')),
          ),
      ],
    ),
  );
}

class _SightTile extends StatelessWidget {
  const _SightTile(this.sight, {required this.isLong});
  final Sight sight;

  /// On a short way it does not matter where it is.
  final bool isLong;

  @override
  Widget build(BuildContext context) {
    final place = [
      if (isLong)
        tr(
          'bei km ${(sight.along / 1000).round()}',
          'at km ${(sight.along / 1000).round()}',
        ),
      if (sight.away >= 100)
        tr(
          '${(sight.away / 50).round() * 50} m abseits',
          '${(sight.away / 50).round() * 50} m off the route',
        ),
    ].join(', ');
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: switch (sight.photo) {
          final photo? => PhotoView(photo, width: 64, height: 56),
          null => SizedBox(
            width: 64,
            height: 56,
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Icon(Icons.place_outlined),
            ),
          ),
        },
      ),
      title: Text(sight.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sight.detail.isNotEmpty)
            Text(sight.detail, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (place.isNotEmpty) Text(place),
        ],
      ),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => _SightSheet(sight, Services.of(context)),
      ),
    );
  }
}

/// More about one place.
class _SightSheet extends StatefulWidget {
  const _SightSheet(this.sight, this.services);
  final Sight sight;
  final AppServices services;

  @override
  State<_SightSheet> createState() => _SightSheetState();
}

class _SightSheetState extends State<_SightSheet> {
  Article? _article;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Article? article;
    try {
      article = await widget.services.guide.article(
        widget.sight.title,
        wanted: () => mounted,
      );
    } catch (_) {
      // The link to the article is there anyway.
    }
    if (!mounted) return;
    setState(() {
      _article = article;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sight = widget.sight;
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (sight.photo case final photo?)
                GestureDetector(
                  onTap: () => _open(context, [photo], 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: PhotoView(photo, height: 200),
                  ),
                ),
              Text(sight.title, style: theme.textTheme.titleLarge),
              if (_article?.text ?? sight.detail case final text
                  when text.isNotEmpty)
                Text(text),
              if (_isLoading) const LinearProgressIndicator(),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () =>
                      openPage(context, articleUrl(sight.title, language)),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    tr('Auf Wikipedia weiterlesen', 'Read on at Wikipedia'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
