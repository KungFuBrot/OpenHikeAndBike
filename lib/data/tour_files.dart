import 'dart:convert';
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';
import 'package:xml/xml.dart';

import '../language.dart';
import '../logic/geo.dart';
import '../logic/given_tour.dart';
import '../logic/stats.dart';
import '../models.dart';
import 'tour_store.dart';

enum ExportFormat {
  json('json', 'application/json'),
  gpx('gpx', 'application/gpx+xml');

  const ExportFormat(this.extension, this.mimeType);
  final String extension;
  final String mimeType;
}

/// Reads and writes tour files.
///
/// JSON is the app's own format and keeps everything. GPX is for other apps
/// and carries the track with elevation and heart rate.
abstract final class TourFiles {
  // The first name of the app. It stays, so that old files and old versions
  // still work together.
  static const _format = 'openfitbike';
  static const _creator = 'OpenHikeAndBike';
  static const _version = 1;
  static const _gpx = 'http://www.topografix.com/GPX/1/1';
  static const _tpx = 'http://www.garmin.com/xmlschemas/TrackPointExtension/v1';

  /// [weights] go into the app's own format only, and only when all tours are
  /// saved: a single tour is often given to somebody else.
  static Uint8List encode(
    List<TourData> tours,
    ExportFormat format, {
    List<BodyWeight> weights = const [],
  }) => utf8.encode(switch (format) {
    ExportFormat.json => toJson(tours, weights: weights),
    ExportFormat.gpx => toGpx(tours),
  });

  static String fileName(List<TourData> tours, ExportFormat format) {
    String two(int n) => n.toString().padLeft(2, '0');
    if (tours.length != 1) {
      return tr(
        'openhikeandbike-touren.${format.extension}',
        'openhikeandbike-tours.${format.extension}',
      );
    }
    final t = tours.single.tour.start;
    return 'openhikeandbike-${t.year}-${two(t.month)}-${two(t.day)}'
        '-${two(t.hour)}${two(t.minute)}.${format.extension}';
  }

  static String toJson(
    List<TourData> tours, {
    List<BodyWeight> weights = const [],
  }) => jsonEncode({
    'format': _format,
    'version': _version,
    if (weights.isNotEmpty)
      'weights': [
        for (final w in weights) [w.time.millisecondsSinceEpoch, w.kilograms],
      ],
    'tours': [
      for (final data in tours)
        {
          'id': data.tour.id,
          'name': data.tour.name,
          'sport': data.tour.sport.name,
          'bike': data.tour.bike?.name,
          'start': data.tour.start.toUtc().toIso8601String(),
          'end': data.tour.end?.toUtc().toIso8601String(),
          'note': data.tour.note,
          'favorite': data.tour.favorite,
          if (data.tour.indoor) 'indoor': true,
          'pauses': [
            for (final p in data.tour.pauses)
              if (p.to case final to?)
                [p.from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
          ],
          'trackColumns': [
            'timeMs',
            'lat',
            'lon',
            'elevation',
            'speed',
            'accuracy',
            'power',
          ],
          'track': [
            for (final p in data.track)
              [
                p.time.millisecondsSinceEpoch,
                p.lat,
                p.lon,
                p.elevation,
                p.speed,
                p.accuracy,
                p.power,
              ],
          ],
          'healthColumns': ['kind', 'timeMs', 'endMs', 'value', 'source'],
          'health': [
            for (final s in data.health)
              [
                s.kind.name,
                s.time.millisecondsSinceEpoch,
                s.end?.millisecondsSinceEpoch,
                s.value,
                s.source,
              ],
          ],
        },
    ],
  });

  /// The body weights in a file that [decode] has accepted.
  static List<BodyWeight> weights(Uint8List bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes).replaceFirst('\uFEFF', ''));
      return [
        for (final w in (json as Map<String, dynamic>)['weights'] as List)
          BodyWeight(
            DateTime.fromMillisecondsSinceEpoch(w[0] as int),
            (w[1] as num).toDouble(),
          ),
      ];
    } catch (_) {
      // GPX, or a file without weights.
      return const [];
    }
  }

  static String toGpx(List<TourData> tours) {
    final xml = XmlBuilder();
    xml.processing('xml', 'version="1.0" encoding="UTF-8"');
    xml.element(
      'gpx',
      attributes: {
        'version': '1.1',
        'creator': _creator,
        'xmlns': _gpx,
        'xmlns:gpxtpx': _tpx,
      },
      nest: () {
        for (final data in tours) {
          final heart = mergeHeartRate(data.health);
          var next = 0;
          xml.element(
            'trk',
            nest: () {
              xml.element('name', nest: data.tour.name);
              if (data.tour.note.isNotEmpty) {
                xml.element('desc', nest: data.tour.note);
              }
              xml.element(
                'type',
                nest: data.tour.indoor
                    ? 'indoor_cycling'
                    : data.tour.sport.name,
              );
              // The gap between two segments is a pause.
              for (final stretch in data.tour.pauses.split(
                data.track,
                (p) => p.time,
              )) {
                xml.element(
                  'trkseg',
                  nest: () {
                    for (final p in stretch) {
                      while (next + 1 < heart.length &&
                          _gap(heart[next + 1], p) <= _gap(heart[next], p)) {
                        next++;
                      }
                      final hr =
                          heart.isNotEmpty && _gap(heart[next], p) <= 15000
                          ? heart[next].value.round()
                          : null;
                      xml.element(
                        'trkpt',
                        attributes: {
                          'lat': p.lat.toStringAsFixed(7),
                          'lon': p.lon.toStringAsFixed(7),
                        },
                        nest: () {
                          if (p.elevation case final e?) {
                            xml.element('ele', nest: e.toStringAsFixed(1));
                          }
                          xml.element(
                            'time',
                            nest: p.time.toUtc().toIso8601String(),
                          );
                          final power = p.power?.round();
                          if (hr != null || power != null) {
                            xml.element(
                              'extensions',
                              nest: () {
                                if (power != null) {
                                  xml.element('power', nest: '$power');
                                }
                                if (hr == null) return;
                                xml.element(
                                  'gpxtpx:TrackPointExtension',
                                  nest: () =>
                                      xml.element('gpxtpx:hr', nest: '$hr'),
                                );
                              },
                            );
                          }
                        },
                      );
                    }
                  },
                );
              }
            },
          );
        }
      },
    );
    return xml.buildDocument().toXmlString(pretty: true, indent: ' ');
  }

  static int _gap(HealthSample s, TrackPoint p) =>
      s.time.difference(p.time).inMilliseconds.abs();

  /// Reads a file in either format. Throws a [FormatException] with a message
  /// for the user when it is not usable.
  static List<TourData> decode(Uint8List bytes, {String fileName = ''}) {
    final text = _text(bytes);
    final tours = text.startsWith('<')
        ? _fromGpx(text, fileName)
        : text.startsWith('{')
        ? _fromJson(text)
        : throw FormatException(
            tr(
              'Unbekanntes Format. Möglich sind GPX und OpenHikeAndBike-JSON.',
              'Unknown format. Possible are GPX and OpenHikeAndBike JSON.',
            ),
          );
    if (tours.isEmpty) {
      throw FormatException(
        tr('Die Datei enthält keine Tour.', 'The file contains no tour.'),
      );
    }
    return tours;
  }

  static String _text(Uint8List bytes) {
    try {
      return utf8.decode(bytes).replaceFirst('\uFEFF', '').trimLeft();
    } on FormatException {
      throw FormatException(
        tr('Die Datei ist keine Textdatei.', 'The file is not a text file.'),
      );
    }
  }

  static List<TourData> _fromJson(String text) {
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      if (json['format'] != _format) {
        throw FormatException(
          tr(
            'Das ist keine OpenHikeAndBike-Datei.',
            'This is not an OpenHikeAndBike file.',
          ),
        );
      }
      if ((json['version'] as int) > _version) {
        throw FormatException(
          tr(
            'Die Datei stammt aus einer neueren App-Version.',
            'The file comes from a newer version of the app.',
          ),
        );
      }
      DateTime ms(Object? v) => DateTime.fromMillisecondsSinceEpoch(v as int);
      double? number(Object? v) => (v as num?)?.toDouble();
      final result = <TourData>[];
      for (final t in json['tours'] as List) {
        final track = [
          for (final p in (t['track'] as List).cast<List>())
            TrackPoint(
              time: ms(p[0]),
              lat: number(p[1])!,
              lon: number(p[2])!,
              elevation: number(p[3]),
              speed: number(p[4]),
              accuracy: number(p[5]),
              // Files of version 1.13 or older have none.
              power: number(p.elementAtOrNull(6)),
            ),
        ];
        final health = [
          for (final s in t['health'] as List)
            if (HealthKind.parse(s[0] as String) case final kind?)
              HealthSample(
                kind: kind,
                time: ms(s[1]),
                end: s[2] == null ? null : ms(s[2]),
                value: number(s[3])!,
                source: s[4] as String,
              ),
        ];
        final start = DateTime.parse(t['start'] as String).toLocal();
        final end = t['end'] == null
            ? (track.isEmpty ? start : track.last.time)
            : DateTime.parse(t['end'] as String).toLocal();
        final tour = Tour(
          id: t['id'] as String,
          name: t['name'] as String,
          sport: Sport.parse(t['sport'] as String?),
          bike: BikeKind.values.asNameMap()[t['bike']],
          start: start,
          end: end,
          // Files of version 1.8 or older have none of these.
          note: t['note'] as String? ?? '',
          favorite: t['favorite'] as bool? ?? false,
          indoor: t['indoor'] as bool? ?? false,
          pauses: [
            for (final p in t['pauses'] as List? ?? const [])
              Pause(ms(p[0]), ms(p[1])),
          ],
        );
        result.add(TourData(summarize(tour, track, health), track, health));
      }
      return result;
    } on FormatException catch (e) {
      // jsonDecode reports the position in the file, which helps nobody here.
      if (e.source == null) rethrow;
      throw FormatException(
        tr('Die Datei ist beschädigt.', 'The file is damaged.'),
      );
    } on TypeError {
      throw FormatException(
        tr('Die Datei ist beschädigt.', 'The file is damaged.'),
      );
    } on RangeError {
      throw FormatException(
        tr('Die Datei ist beschädigt.', 'The file is damaged.'),
      );
    }
  }

  static XmlDocument _gpxDocument(String text) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(text);
    } on XmlException {
      throw FormatException(
        tr('Die GPX-Datei ist beschädigt.', 'The GPX file is damaged.'),
      );
    }
    if (doc.rootElement.name.local != 'gpx') {
      throw FormatException(
        tr('Das ist keine GPX-Datei.', 'This is not a GPX file.'),
      );
    }
    return doc;
  }

  // Other apps use different prefixes, so only the local names are compared.
  static Iterable<XmlElement> _all(XmlNode node, String name) =>
      node.descendantElements.where((e) => e.name.local == name);

  static String? _child(XmlElement e, String name) => e.childElements
      .where((c) => c.name.local == name)
      .firstOrNull
      ?.innerText
      .trim();

  static String _nameFrom(String fileName) =>
      fileName.replaceFirst(RegExp(r'\.gpx$', caseSensitive: false), '');

  /// Reads the way of a GPX file, to follow it. Times are not needed. Throws a
  /// [FormatException] with a message for the user when it is not usable.
  static GivenTour readRoute(
    Uint8List bytes, {
    String fileName = '',
    Sport sport = Sport.cycling,
  }) {
    final text = _text(bytes);
    if (!text.startsWith('<')) {
      throw FormatException(
        tr('Das ist keine GPX-Datei.', 'This is not a GPX file.'),
      );
    }
    final doc = _gpxDocument(text);
    // A track is the exact way, a route often only its corners.
    var kind = 'trk';
    var lines = _all(doc, kind).toList();
    if (lines.every((l) => _all(l, 'trkpt').length < 2)) {
      kind = 'rte';
      lines = _all(doc, kind).toList();
    }
    final points = <LatLng>[];
    final elevations = <double?>[];
    for (final p in lines.expand((l) => _all(l, '${kind}pt'))) {
      final lat = double.tryParse(p.getAttribute('lat') ?? '');
      final lon = double.tryParse(p.getAttribute('lon') ?? '');
      if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
        continue;
      }
      final point = LatLng(lat, lon);
      if (points.lastOrNull == point) continue;
      points.add(point);
      elevations.add(double.tryParse(_child(p, 'ele') ?? ''));
    }
    final length = lengthOf(points);
    if (length < 50) {
      throw FormatException(
        tr('Die Datei enthält keinen Weg.', 'The file contains no route.'),
      );
    }
    final hints = [
      for (final l in lines) _child(l, 'type')?.toLowerCase() ?? '',
    ].join(' ');
    final name =
        _child(lines.first, 'name') ??
        _all(
          doc,
          'metadata',
        ).map((m) => _child(m, 'name')).nonNulls.firstOrNull ??
        '';
    final title = name.isNotEmpty
        ? name
        : fileName.isNotEmpty
        ? _nameFrom(fileName)
        : tr('Tour aus GPX-Datei', 'Tour from a GPX file');
    // Recorded tracks have a point for every second, which only costs time.
    final keep = simplifiedIndexes(points, 2);
    return GivenTour(
      name: title,
      fileId: _fileId(title, points),
      sport: RegExp('hik|walk|foot').hasMatch(hints)
          ? Sport.hiking
          : RegExp('cycl|bik|ride').hasMatch(hints)
          ? Sport.cycling
          : sport,
      points: [for (final i in keep) points[i]],
      elevations: [for (final i in keep) elevations[i]],
      loose: length / (points.length - 1) > 400,
    );
  }

  /// The same for the same way with the same name.
  static String _fileId(String name, List<LatLng> points) {
    // Two sums, each small enough for the exact numbers of a browser.
    var (a, b) = (7, 11);
    void add(int value) {
      a = (a * 31 + value) % 0x1FFFFFFF;
      b = (b * 37 + value) % 0x1FFFFFFF;
    }

    name.codeUnits.forEach(add);
    for (final p in points) {
      add((p.latitude * 1e5).round());
      add((p.longitude * 1e5).round());
    }
    return '${PlannedRoute.filePrefix}'
        '${a.toRadixString(16)}-${b.toRadixString(16)}';
  }

  static List<TourData> _fromGpx(String text, String fileName) {
    final (all, child) = (_all, _child);
    final doc = _gpxDocument(text);
    // In other files a new segment can also mean that GPS was lost.
    final own = doc.rootElement.getAttribute('creator') == _creator;
    final result = <TourData>[];
    var untimed = false;
    for (final trk in all(doc, 'trk')) {
      final track = <TrackPoint>[];
      final health = <HealthSample>[];
      final pauses = <Pause>[];
      XmlNode? segment;
      for (final p in all(trk, 'trkpt')) {
        final time = DateTime.tryParse(child(p, 'time') ?? '')?.toLocal();
        final lat = double.tryParse(p.getAttribute('lat') ?? '');
        final lon = double.tryParse(p.getAttribute('lon') ?? '');
        if (time == null || lat == null || lon == null) {
          untimed = true;
          continue;
        }
        if (own && segment != null && segment != p.parent) {
          const moment = Duration(milliseconds: 1);
          pauses.add(Pause(track.last.time.add(moment), time));
        }
        segment = p.parent;
        track.add(
          TrackPoint(
            time: time,
            lat: lat,
            lon: lon,
            elevation: double.tryParse(child(p, 'ele') ?? ''),
            power: double.tryParse(
              all(p, 'power').firstOrNull?.innerText ?? '',
            ),
          ),
        );
        final hr = double.tryParse(all(p, 'hr').firstOrNull?.innerText ?? '');
        if (hr != null && hr > 0) {
          health.add(
            HealthSample(
              kind: HealthKind.heartRate,
              time: time,
              value: hr,
              source: 'gpx',
            ),
          );
        }
      }
      if (track.isEmpty) continue;
      track.sort((a, b) => a.time.compareTo(b.time));
      final type = child(trk, 'type')?.toLowerCase() ?? '';
      final name = child(trk, 'name') ?? '';
      final tour = Tour(
        id: newId(),
        name: name.isNotEmpty
            ? name
            : fileName.isNotEmpty
            ? _nameFrom(fileName)
            : tr('Importierte Tour', 'Imported tour'),
        note: child(trk, 'desc') ?? '',
        sport: type.contains('hik') || type.contains('walk')
            ? Sport.hiking
            : Sport.cycling,
        indoor: type.contains('indoor') || type.contains('virtual'),
        start: track.first.time,
        end: track.last.time,
        pauses: pauses,
      );
      result.add(TourData(summarize(tour, track, health), track, health));
    }
    if (result.isEmpty && untimed) {
      throw NoTimesException(
        tr(
          'Die GPX-Datei enthält keine Zeitstempel. '
              'Öffne sie unter „Planen“ als fertige Tour.',
          'The GPX file contains no times. Open it under “Plan” as a '
              'ready-made tour.',
        ),
      );
    }
    return result;
  }
}

/// A GPX file with a way to follow instead of a tour that somebody did.
class NoTimesException extends FormatException {
  const NoTimesException(super.message);
}

/// Saves imported tours and skips those that are already there.
Future<({int added, int skipped})> importTours(
  TourStore store,
  List<TourData> tours,
) async {
  final existing = await store.tours();
  final ids = {for (final t in existing) t.id};
  int second(Tour t) => t.start.millisecondsSinceEpoch ~/ 1000;
  final starts = {for (final t in existing) second(t)};
  var added = 0;
  for (final data in tours) {
    if (!ids.add(data.tour.id) || !starts.add(second(data.tour))) continue;
    await store.insert(data);
    added++;
  }
  return (added: added, skipped: tours.length - added);
}
