import 'package:latlong2/latlong.dart';

import 'language.dart';
import 'logic/pauses.dart';

export 'logic/pauses.dart';

/// Kind of activity.
enum Sport {
  cycling(
    label: ('Radfahren', 'Cycling'),
    tourLabel: ('Radtour', 'Bike tour'),
    preferLabel: (
      'Radwege bevorzugen, auch mit Umweg',
      'Prefer cycle paths, even with a detour',
    ),
    waysLabel: ('Radwege', 'Cycle paths'),
    pathLabel: ('Radweg', 'Cycle path'),
    minMovingSpeed: 0.8,
    minHeadingSpeed: 1.2,
    announceAt: 60,
  ),
  hiking(
    label: ('Wandern', 'Hiking'),
    tourLabel: ('Wanderung', 'Hike'),
    preferLabel: ('Wanderwege bevorzugen', 'Prefer hiking trails'),
    waysLabel: ('Wanderwege', 'Hiking trails'),
    pathLabel: ('Fußweg', 'Footpath'),
    minMovingSpeed: 0.3,
    minHeadingSpeed: 0.6,
    announceAt: 25,
  );

  const Sport({
    required this._label,
    required this._tourLabel,
    required this._preferLabel,
    required this._waysLabel,
    required this._pathLabel,
    required this.minMovingSpeed,
    required this.minHeadingSpeed,
    required this.announceAt,
  });

  // In German and English.
  final (String, String) _label;
  final (String, String) _tourLabel;
  final (String, String) _preferLabel;
  final (String, String) _waysLabel;
  final (String, String) _pathLabel;

  String get label => tr(_label.$1, _label.$2);
  String get tourLabel => tr(_tourLabel.$1, _tourLabel.$2);

  /// The switch for routes on [pathLabel].
  String get preferLabel => tr(_preferLabel.$1, _preferLabel.$2);
  String get waysLabel => tr(_waysLabel.$1, _waysLabel.$2);
  String get pathLabel => tr(_pathLabel.$1, _pathLabel.$2);

  /// Metres per second. Slower counts as a rest.
  final double minMovingSpeed;

  /// Metres per second. Slower, GPS gives no useful direction.
  final double minHeadingSpeed;

  /// Metres before a turn at which the phone vibrates.
  final double announceAt;

  static Sport parse(String? name) =>
      values.firstWhere((s) => s.name == name, orElse: () => Sport.cycling);
}

/// Kinds of bikes with usual values for air drag (drag area in square metres),
/// rolling resistance and weight in kilograms. Assumptions, not measurements.
enum BikeKind {
  road('Rennrad', 'Road bike', dragArea: 0.36, rolling: 0.005, weight: 9),
  gravel(
    'Gravelbike',
    'Gravel bike',
    dragArea: 0.42,
    rolling: 0.008,
    weight: 11,
  ),
  trekking(
    'Trekkingrad',
    'Trekking bike',
    dragArea: 0.55,
    rolling: 0.007,
    weight: 16,
  ),
  mountain(
    'Mountainbike',
    'Mountain bike',
    dragArea: 0.56,
    rolling: 0.012,
    weight: 14,
  ),
  electric('E-Bike', 'E-bike', dragArea: 0.55, rolling: 0.008, weight: 25);

  const BikeKind(
    this._german,
    this._english, {
    required this.dragArea,
    required this.rolling,
    required this.weight,
  });
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
  final double dragArea;
  final double rolling;
  final double weight;

  /// With a motor, speed says nothing about the rider's power.
  bool get hasMotor => this == electric;
}

/// Health values the app reads.
enum HealthKind {
  heartRate('Puls', 'Heart rate', 'bpm'),
  restingHeartRate('Ruhepuls', 'Resting pulse', 'bpm'),
  hrv('HRV (RMSSD)', 'HRV (RMSSD)', 'ms'),
  oxygen('Sauerstoff', 'Oxygen', '%'),
  respiratoryRate('Atemfrequenz', 'Breathing rate', '/min'),
  steps('Schritte', 'Steps', ''),
  activeEnergy('Aktive Kalorien', 'Active calories', 'kcal'),
  totalEnergy('Kalorien gesamt', 'Total calories', 'kcal'),
  skinTemperature('Hauttemperatur', 'Skin temperature', '°C'),
  bodyTemperature('Körpertemperatur', 'Body temperature', '°C'),
  vo2Max('VO₂max', 'VO₂max', ''),
  systolic('Blutdruck oben', 'Upper blood pressure', 'mmHg'),
  diastolic('Blutdruck unten', 'Lower blood pressure', 'mmHg'),
  sleep('Schlaf', 'Sleep', 'min'),
  sleepAwake('Wach', 'Awake', 'min'),
  sleepLight('Leichter Schlaf', 'Light sleep', 'min'),
  sleepDeep('Tiefschlaf', 'Deep sleep', 'min'),
  sleepRem('REM-Schlaf', 'REM sleep', 'min');

  const HealthKind(this._german, this._english, this.unit);
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
  final String unit;

  /// Amounts that belong to an interval and are added up. The other kinds are
  /// single measurements.
  bool get isAmount =>
      this == steps || this == activeEnergy || this == totalEnergy;

  /// Measured during sleep, so an evening belongs to the next day.
  bool get isNightly =>
      this == restingHeartRate ||
      this == hrv ||
      this == oxygen ||
      this == respiratoryRate ||
      this == skinTemperature;

  /// Sleep and its stages: stretches of time.
  bool get isSleep => name.startsWith('sleep');

  static HealthKind? parse(String? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// Source name of samples that came from the Bluetooth sensor.
const bluetoothSource = 'bluetooth';

/// Source name of steps counted by the phone itself.
const phoneSource = 'phone';

/// Whether the app measured a sample itself. Reading Health Connect again must
/// not replace it.
bool isOwnSource(String source) =>
    source == bluetoothSource || source == phoneSource;

class HealthSample {
  const HealthSample({
    required this.kind,
    required this.time,
    required this.value,
    this.end,
    this.source = '',
    this.device,
  });

  final HealthKind kind;
  final DateTime time;

  /// End of the interval for amounts, otherwise null.
  final DateTime? end;
  final double value;

  /// The app that wrote it into Health Connect, or one of the names above.
  final String source;

  /// Model of the device that measured it, null when its app does not say. Only
  /// known right after reading from Health Connect, not stored.
  final String? device;
}

class TrackPoint {
  const TrackPoint({
    required this.time,
    required this.lat,
    required this.lon,
    this.elevation,
    this.speed,
    this.accuracy,
    this.heading,
    this.power,
  });

  final DateTime time;
  final double lat;
  final double lon;

  /// Metres.
  final double? elevation;

  /// Metres per second.
  final double? speed;

  /// Horizontal accuracy in metres.
  final double? accuracy;

  /// Direction of travel in degrees. Only used live, not stored.
  final double? heading;

  /// Watts on the pedals, measured by a smart trainer.
  final double? power;

  LatLng get position => LatLng(lat, lon);
}

/// Summary of a recorded or imported tour. The track and the health samples
/// are loaded separately because they are large.
class Tour {
  const Tour({
    required this.id,
    required this.name,
    required this.sport,
    required this.start,
    this.end,
    this.distance = 0,
    this.moving = Duration.zero,
    this.ascent = 0,
    this.averageHeartRate,
    this.maxHeartRate,
    this.energy,
    this.heartSeconds,
    this.maxSpeed,
    this.outline,
    this.bike,
    this.pauses = const [],
    this.note = '',
    this.favorite = false,
    this.indoor = false,
    this.power,
  });

  final String id;
  final String name;
  final Sport sport;
  final DateTime start;

  /// Null while the tour is being recorded.
  final DateTime? end;

  /// Oldest first. They do not count for any of the numbers.
  final List<Pause> pauses;

  /// What the user wrote about it.
  final String note;
  final bool favorite;

  /// Ridden on a smart trainer, so the way is a virtual one.
  final bool indoor;

  /// Mean of the measured watts while moving. Null without a smart trainer.
  final double? power;

  /// Metres.
  final double distance;
  final Duration moving;

  /// Metres climbed.
  final double ascent;
  final double? averageHeartRate;
  final double? maxHeartRate;

  /// Kilocalories from Health Connect. Without them the app estimates, see
  /// `estimateEnergy`.
  final double? energy;

  /// Seconds spent at each heart rate. Heart rate zones come from this, so they
  /// stay right when the maximum heart rate changes. Null for tours saved by
  /// version 1.1 or older until the app has added it.
  final Map<int, int>? heartSeconds;

  /// Metres per second. Null for tours saved by version 1.2 or older until the
  /// app has added it.
  final double? maxSpeed;

  /// Rough shape of the way for the list. Null for tours saved by version 1.2
  /// or older until the app has added it.
  final List<LatLng>? outline;

  /// The bike of a bike tour, for the power estimate. Null on a hike and
  /// indoors.
  final BikeKind? bike;

  /// From start to end without the pauses.
  Duration get duration => (end ?? start).difference(start) - paused;

  Duration get paused => pauses.between(start, end ?? start);

  /// Metres per second while moving.
  double get averageSpeed =>
      moving.inSeconds == 0 ? 0 : distance * 1000 / moving.inMilliseconds;

  Tour copyWith({
    String? name,
    DateTime? end,
    Sport? sport,
    BikeKind? bike,
    List<Pause>? pauses,
    String? note,
    bool? favorite,
  }) => Tour(
    id: id,
    name: name ?? this.name,
    sport: sport ?? this.sport,
    start: start,
    end: end ?? this.end,
    distance: distance,
    moving: moving,
    ascent: ascent,
    averageHeartRate: averageHeartRate,
    maxHeartRate: maxHeartRate,
    energy: energy,
    heartSeconds: heartSeconds,
    maxSpeed: maxSpeed,
    outline: outline,
    bike: bike ?? this.bike,
    pauses: pauses ?? this.pauses,
    note: note ?? this.note,
    favorite: favorite ?? this.favorite,
    indoor: indoor,
    power: power,
  );

  /// Ends the tour. When it is still paused, the last pause was its end.
  Tour finishedAt(DateTime time) => switch (pauses.lastOrNull) {
    Pause(:final from, to: null) => copyWith(
      end: from.isBefore(time) ? from : time,
      pauses: pauses.sublist(0, pauses.length - 1),
    ),
    _ => copyWith(end: time),
  };
}

/// A tour with everything that belongs to it.
class TourData {
  const TourData(this.tour, this.track, this.health);
  final Tour tour;
  final List<TrackPoint> track;
  final List<HealthSample> health;
}

/// One entry in the user's weight log.
class BodyWeight {
  const BodyWeight(this.time, this.kilograms);
  final DateTime time;
  final double kilograms;
}

class Place {
  const Place(this.name, this.position, {this.detail = ''});
  final String name;
  final String detail;
  final LatLng position;
}

enum TurnKind {
  straight('Geradeaus weiter', 'Straight on'),
  slightLeft('Leicht links halten', 'Bear left'),
  left('Links abbiegen', 'Turn left'),
  sharpLeft('Scharf links abbiegen', 'Turn sharp left'),
  slightRight('Leicht rechts halten', 'Bear right'),
  right('Rechts abbiegen', 'Turn right'),
  sharpRight('Scharf rechts abbiegen', 'Turn sharp right'),
  keepLeft('Links halten', 'Keep left'),
  keepRight('Rechts halten', 'Keep right'),
  uTurn('Wenden', 'Turn around'),
  roundabout('Im Kreisverkehr', 'At the roundabout'),
  arrive('Ziel erreicht', 'Destination reached');

  const TurnKind(this._german, this._english);
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
}

/// What a stretch of a route is, seen from the bike or on foot.
enum WayKind {
  /// Made for the sport and apart from cars: a cycle path, or a footpath.
  own,

  /// Only a painted lane, or shared with buses.
  lane,

  /// By bike: a track, park way or trail that is not signposted for bikes.
  nature,
  quiet,

  /// A main road without a way for the sport.
  busy;

  String label(Sport sport) => switch ((this, sport)) {
    (own, Sport.cycling) => tr('Radweg', 'Cycle path'),
    (own, Sport.hiking) => tr('Fuß- und Wanderweg', 'Footpath or trail'),
    (lane, _) => tr('Radstreifen', 'Cycle lane'),
    (nature, _) => tr('Feld-, Wald-, Parkweg', 'Track or park way'),
    (quiet, Sport.cycling) => tr('Nebenstraße', 'Side street'),
    (quiet, Sport.hiking) => tr('Straße', 'Street'),
    (busy, Sport.cycling) => tr('Hauptstraße', 'Main road'),
    (busy, Sport.hiking) => tr(
      'Hauptstraße ohne Gehweg',
      'Main road without a pavement',
    ),
  };
}

enum GroundKind {
  smooth('Glatt', 'Smooth'),
  fine('Feiner Kies', 'Fine gravel'),
  rough('Schotter, Erde', 'Gravel, earth'),
  cobbles('Kopfsteinpflaster', 'Cobbles'),
  unknown('Unbekannt', 'Unknown');

  const GroundKind(this._german, this._english);
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
}

/// A stretch of a route on the same kind of way and ground.
class WaySection {
  const WaySection(
    this.from,
    this.to, {
    required this.way,
    required this.ground,
    required this.metres,
  });

  /// Indexes into the route's points.
  final int from;
  final int to;
  final WayKind way;
  final GroundKind ground;
  final int metres;
}

/// A place on the way that the route has to pass.
class Via {
  const Via(this.place, this.pointIndex);
  final Place place;

  /// Index into the route's points.
  final int pointIndex;
}

class Turn {
  const Turn(this.pointIndex, this.kind, {this.roundaboutExit = 0});

  /// Index into the route's points.
  final int pointIndex;
  final TurnKind kind;
  final int roundaboutExit;

  String get text => kind == TurnKind.roundabout && roundaboutExit > 0
      ? tr(
          'Im Kreisverkehr: $roundaboutExit. Ausfahrt',
          'At the roundabout: exit $roundaboutExit',
        )
      : kind.label;
}

/// What OpenStreetMap knows about a signposted way besides its line.
class WayFacts {
  const WayFacts({
    required this.id,
    this.text = '',
    this.sign = '',
    this.website,
    this.articles = const {},
    this.wikidata,
    this.picture,
  });

  factory WayFacts.fromTags(int id, Map<String, dynamic> tags) {
    final code = language.code;
    String? first(List<String> names) => names
        .map((n) => (tags[n] as String?)?.trim())
        .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
    final text = first(['description:$code', 'description']) ?? '';
    final sign = first(['symbol:$code', 'symbol']) ?? '';
    // With its language in front, like "de:Rennsteig".
    final article = first(['wikipedia']) ?? '';
    return WayFacts(
      id: id,
      text: text == tags['name'] ? '' : text,
      // Some are written in code, and some in English.
      sign: RegExp(tr(r'\bon\b|_', '_')).hasMatch(sign) ? '' : sign,
      website: _webAddress(first(['website', 'contact:website', 'url'])),
      articles: {
        for (final l in Language.values)
          l:
              ?first(['wikipedia:${l.code}']) ??
              (article.startsWith('${l.code}:') ? article.substring(3) : null),
      },
      wikidata: first(['wikidata']),
      picture: _commonsFile(first(['wikimedia_commons', 'image'])),
    );
  }

  factory WayFacts.fromJson(Map<String, dynamic> json) => WayFacts(
    id: json['id'] as int,
    text: json['text'] as String? ?? '',
    sign: json['sign'] as String? ?? '',
    website: _webAddress(json['website'] as String?),
    articles: {
      Language.german: ?json['article'] as String?,
      Language.english: ?json['articleEn'] as String?,
    },
    wikidata: json['wikidata'] as String?,
    picture: json['picture'] as String?,
  );

  /// The number of the relation.
  final int id;
  final String text;

  /// What the signs on the way look like.
  final String sign;
  final Uri? website;

  /// The titles of its articles on Wikipedia.
  final Map<Language, String> articles;
  final String? wikidata;

  /// A file on Wikimedia Commons, without the namespace.
  final String? picture;

  Map<String, Object?> toJson() => {
    'id': id,
    if (text.isNotEmpty) 'text': text,
    if (sign.isNotEmpty) 'sign': sign,
    if (website != null) 'website': '$website',
    'article': ?articles[Language.german],
    'articleEn': ?articles[Language.english],
    if (wikidata != null) 'wikidata': wikidata,
    if (picture != null) 'picture': picture,
  };

  /// Anybody can write into the map data, so only pages of the web count.
  static Uri? _webAddress(String? text) {
    if (text == null) return null;
    // Several addresses are parted by a semicolon.
    final one = text.split(';').first.trim();
    final uri = Uri.tryParse(one.contains('://') ? one : 'https://$one');
    if (uri == null || !uri.host.contains('.')) return null;
    return uri.isScheme('https') || uri.isScheme('http') ? uri : null;
  }

  static String? _commonsFile(String? text) {
    if (text == null) return null;
    final match =
        RegExp(r'^(?:.*/wiki/)?File:([^;]+)$').firstMatch(text) ??
        RegExp(r'//upload\.wikimedia\.org/wikipedia/commons/\w/\w\w/([^/?]+)$')
            .firstMatch(text);
    final file = match?[1];
    if (file == null) return null;
    try {
      final name = Uri.decodeComponent(file).replaceAll('_', ' ').trim();
      // As Commons spells it.
      return name.isEmpty ? null : name[0].toUpperCase() + name.substring(1);
    } on ArgumentError {
      return null;
    }
  }
}

class PlannedRoute {
  const PlannedRoute({
    required this.id,
    required this.name,
    required this.sport,
    required this.created,
    required this.start,
    required this.destination,
    required this.points,
    required this.turns,
    required this.distance,
    required this.duration,
    required this.ascent,
    required this.pathShare,
    required this.busyShare,
    required this.preferPaths,
    this.bike,
    this.heights = const [],
    this.vias = const [],
    this.sections = const [],
    this.given = false,
    this.loose = false,
    this.grade = 0,
    this.facts,
  });

  final String id;
  final String name;
  final Sport sport;
  final DateTime created;
  final Place start;
  final Place destination;
  final List<LatLng> points;

  /// Metres above sea level at each point, null where unknown. Empty when none
  /// is known, as on routes saved before version 1.9.
  final List<double?> heights;
  final List<Turn> turns;

  /// Metres.
  final double distance;
  final Duration duration;
  final double ascent;

  /// Part of the distance on ways made for the sport, 0 to 1: cycle paths,
  /// lanes and bicycle streets, or footpaths and trails.
  final double pathShare;

  /// Part of the distance on main roads without such a way, 0 to 1.
  final double busyShare;
  final bool preferPaths;

  /// The bike whose tyres the ground suits.
  final BikeKind? bike;

  /// Places in between, in riding order.
  final List<Via> vias;

  /// Kinds of way and ground. Empty on routes saved before version 1.5.
  final List<WaySection> sections;

  /// A tour from elsewhere. Its line stays, also when the user leaves it.
  final bool given;

  /// Only single places on the way are known, not yet the line between them.
  final bool loose;

  /// The hardest part of a hike on the SAC scale, 1 to 6. 0 is unknown.
  final int grade;

  /// Of a signposted way.
  final WayFacts? facts;

  PlannedRoute copyWith({String? id, List<double?>? heights}) => PlannedRoute(
    id: id ?? this.id,
    name: name,
    sport: sport,
    created: created,
    start: start,
    destination: destination,
    points: points,
    turns: turns,
    distance: distance,
    duration: duration,
    ascent: ascent,
    pathShare: pathShare,
    busyShare: busyShare,
    preferPaths: preferPaths,
    bike: bike,
    heights: heights ?? this.heights,
    vias: vias,
    sections: sections,
    given: given,
    loose: loose,
    grade: grade,
    facts: facts,
  );

  /// Begins the id of every tour from a GPX file.
  static const filePrefix = 'gpx-';

  /// Comes from a GPX file.
  bool get isFromFile => id.startsWith(filePrefix);

  bool get isRoundTrip => start.position == destination.position;

  /// What a tour along this route is called.
  String get tourName => given
      ? name
      : isRoundTrip
      ? tr(
          'Rundtour über ${vias.map((v) => v.place.name).join(', ')}',
          'Round trip via ${vias.map((v) => v.place.name).join(', ')}',
        )
      : tr(
          '${sport.tourLabel} nach ${destination.name}',
          '${sport.tourLabel} to ${destination.name}',
        );

  static String nameFor(Place start, List<Place> vias, Place destination) {
    final over = vias.map((p) => p.name).join(', ');
    if (start.position == destination.position) {
      return tr(
        'Rundtour ab ${start.name} über $over',
        'Round trip from ${start.name} via $over',
      );
    }
    return '${start.name} – ${destination.name}'
        '${vias.isEmpty ? '' : tr(' über $over', ' via $over')}';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'sport': sport.name,
    'created': created.millisecondsSinceEpoch,
    'start': _placeToJson(start),
    'destination': _placeToJson(destination),
    'points': [
      for (final p in points) [p.latitude, p.longitude],
    ],
    if (heights.isNotEmpty) 'heights': heights,
    'turns': [
      for (final t in turns) [t.pointIndex, t.kind.name, t.roundaboutExit],
    ],
    'distance': distance,
    'duration': duration.inSeconds,
    'ascent': ascent,
    'cyclewayShare': pathShare,
    'busyShare': busyShare,
    'preferCycleways': preferPaths,
    'vias': [
      for (final v in vias) {..._placeToJson(v.place), 'index': v.pointIndex},
    ],
    'bike': bike?.name,
    'sections': [
      for (final s in sections)
        [s.from, s.to, s.way.name, s.ground.name, s.metres],
    ],
    if (given) 'given': true,
    if (loose) 'loose': true,
    if (grade > 0) 'grade': grade,
    if (facts != null) 'way': facts!.toJson(),
  };

  static PlannedRoute fromJson(Map<String, dynamic> json) => PlannedRoute(
    id: json['id'] as String,
    name: json['name'] as String,
    sport: Sport.parse(json['sport'] as String?),
    created: DateTime.fromMillisecondsSinceEpoch(json['created'] as int),
    start: _placeFromJson(json['start'] as Map<String, dynamic>),
    destination: _placeFromJson(json['destination'] as Map<String, dynamic>),
    points: [
      for (final p in json['points'] as List)
        LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
    heights: [
      for (final h in json['heights'] as List? ?? const [])
        (h as num?)?.toDouble(),
    ],
    turns: [
      for (final t in json['turns'] as List)
        Turn(
          t[0] as int,
          TurnKind.values.byName(t[1] as String),
          roundaboutExit: t[2] as int,
        ),
    ],
    distance: (json['distance'] as num).toDouble(),
    duration: Duration(seconds: json['duration'] as int),
    ascent: (json['ascent'] as num).toDouble(),
    pathShare: (json['cyclewayShare'] as num).toDouble(),
    busyShare: (json['busyShare'] as num).toDouble(),
    preferPaths: json['preferCycleways'] as bool,
    vias: [
      // Routes saved by version 1.0 have none.
      for (final v in json['vias'] as List? ?? const [])
        Via(_placeFromJson(v as Map<String, dynamic>), v['index'] as int),
    ],
    bike: BikeKind.values.asNameMap()[json['bike']],
    sections: [
      for (final s in json['sections'] as List? ?? const [])
        WaySection(
          s[0] as int,
          s[1] as int,
          way: WayKind.values.byName(s[2] as String),
          ground: GroundKind.values.byName(s[3] as String),
          metres: s[4] as int,
        ),
    ],
    given: json['given'] as bool? ?? false,
    loose: json['loose'] == true,
    grade: json['grade'] as int? ?? 0,
    facts: switch (json['way']) {
      final Map<String, dynamic> way => WayFacts.fromJson(way),
      _ => null,
    },
  );

  static Map<String, Object?> _placeToJson(Place p) => {
    'name': p.name,
    'detail': p.detail,
    'lat': p.position.latitude,
    'lon': p.position.longitude,
  };

  static Place _placeFromJson(Map<String, dynamic> json) => Place(
    json['name'] as String,
    LatLng((json['lat'] as num).toDouble(), (json['lon'] as num).toDouble()),
    detail: json['detail'] as String? ?? '',
  );
}
