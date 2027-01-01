import 'dart:convert';

import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models.dart';
import 'tour_store.dart';

class SqliteStore implements TourStore {
  SqliteStore._(this._db);
  final Database _db;

  static Future<SqliteStore> open({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final f = factory ?? databaseFactory;
    final db = await f.openDatabase(
      path ?? p.join(await f.getDatabasesPath(), 'openfitbike.db'),
      options: OpenDatabaseOptions(
        version: 7,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE tours(
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              sport TEXT NOT NULL,
              start_ms INTEGER NOT NULL,
              end_ms INTEGER,
              distance_m REAL NOT NULL,
              moving_ms INTEGER NOT NULL,
              ascent_m REAL NOT NULL,
              average_heart_rate REAL,
              max_heart_rate REAL,
              energy_kcal REAL,
              heart_seconds TEXT,
              max_speed REAL,
              outline TEXT,
              bike TEXT,
              pauses TEXT,
              note TEXT,
              favorite INTEGER,
              indoor INTEGER,
              power REAL)''');
          await db.execute('''
            CREATE TABLE track_points(
              tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
              time_ms INTEGER NOT NULL,
              lat REAL NOT NULL,
              lon REAL NOT NULL,
              elevation REAL,
              speed REAL,
              accuracy REAL,
              power REAL)''');
          await db.execute(
            'CREATE INDEX track_points_tour ON track_points(tour_id, time_ms)',
          );
          await db.execute('''
            CREATE TABLE health_samples(
              tour_id TEXT NOT NULL REFERENCES tours(id) ON DELETE CASCADE,
              kind TEXT NOT NULL,
              time_ms INTEGER NOT NULL,
              end_ms INTEGER,
              value REAL NOT NULL,
              source TEXT NOT NULL)''');
          await db.execute(
            'CREATE INDEX health_samples_tour ON health_samples(tour_id, time_ms)',
          );
          await db.execute('''
            CREATE TABLE planned_routes(
              id TEXT PRIMARY KEY,
              created_ms INTEGER NOT NULL,
              json TEXT NOT NULL)''');
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await db.execute('ALTER TABLE tours ADD COLUMN heart_seconds TEXT');
          }
          if (from < 3) {
            await db.execute('ALTER TABLE tours ADD COLUMN max_speed REAL');
          }
          if (from < 4) {
            await db.execute('ALTER TABLE tours ADD COLUMN outline TEXT');
          }
          if (from < 5) {
            await db.execute('ALTER TABLE tours ADD COLUMN bike TEXT');
          }
          if (from < 6) {
            await db.execute('ALTER TABLE tours ADD COLUMN pauses TEXT');
            await db.execute('ALTER TABLE tours ADD COLUMN note TEXT');
            await db.execute('ALTER TABLE tours ADD COLUMN favorite INTEGER');
          }
          if (from < 7) {
            await db.execute('ALTER TABLE tours ADD COLUMN indoor INTEGER');
            await db.execute('ALTER TABLE tours ADD COLUMN power REAL');
            await db.execute('ALTER TABLE track_points ADD COLUMN power REAL');
          }
        },
      ),
    );
    return SqliteStore._(db);
  }

  Future<void> close() => _db.close();

  @override
  Future<List<Tour>> tours() async => [
    for (final row in await _db.query(
      'tours',
      where: 'end_ms IS NOT NULL',
      orderBy: 'start_ms DESC',
    ))
      _tour(row),
  ];

  @override
  Future<List<Tour>> unfinishedTours() async => [
    for (final row in await _db.query('tours', where: 'end_ms IS NULL'))
      _tour(row),
  ];

  @override
  Future<TourData?> load(String id) async {
    final rows = await _db.query('tours', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return TourData(
      _tour(rows.single),
      await _all(
        'track_points',
        id,
        (r) => TrackPoint(
          time: _time(r['time_ms'])!,
          lat: r['lat'] as double,
          lon: r['lon'] as double,
          elevation: r['elevation'] as double?,
          speed: r['speed'] as double?,
          accuracy: r['accuracy'] as double?,
          power: r['power'] as double?,
        ),
      ),
      await _all('health_samples', id, (r) {
        final kind = HealthKind.parse(r['kind'] as String);
        return kind == null
            ? null
            : HealthSample(
                kind: kind,
                time: _time(r['time_ms'])!,
                end: _time(r['end_ms']),
                value: r['value'] as double,
                source: r['source'] as String,
              );
      }),
    );
  }

  /// All rows of a tour by time. Read in parts, so that a long tour does not
  /// stop the app for a moment.
  Future<List<T>> _all<T extends Object>(
    String table,
    String id,
    T? Function(Map<String, Object?> row) read,
  ) async {
    const size = 2000;
    final result = <T>[];
    for (var offset = 0; ; offset += size) {
      final rows = await _db.query(
        table,
        where: 'tour_id = ?',
        whereArgs: [id],
        orderBy: 'time_ms, rowid',
        limit: size,
        offset: offset,
      );
      result.addAll(rows.map(read).nonNulls);
      if (rows.length < size) return result;
    }
  }

  @override
  Future<void> saveTour(Tour tour) => _saveTour(_db, tour);

  Future<void> _saveTour(DatabaseExecutor db, Tour t) async {
    final row = {
      'id': t.id,
      'name': t.name,
      'sport': t.sport.name,
      'start_ms': t.start.millisecondsSinceEpoch,
      'end_ms': t.end?.millisecondsSinceEpoch,
      'distance_m': t.distance,
      'moving_ms': t.moving.inMilliseconds,
      'ascent_m': t.ascent,
      'average_heart_rate': t.averageHeartRate,
      'max_heart_rate': t.maxHeartRate,
      'energy_kcal': t.energy,
      'max_speed': t.maxSpeed,
      'bike': t.bike?.name,
      'note': t.note,
      'favorite': t.favorite ? 1 : 0,
      'indoor': t.indoor ? 1 : 0,
      'power': t.power,
      'pauses': t.pauses.isEmpty
          ? null
          : jsonEncode([
              for (final p in t.pauses)
                [p.from.millisecondsSinceEpoch, p.to?.millisecondsSinceEpoch],
            ]),
      'outline': t.outline == null
          ? null
          : jsonEncode([
              for (final p in t.outline!) [p.latitude, p.longitude],
            ]),
      'heart_seconds': t.heartSeconds == null
          ? null
          : jsonEncode({
              for (final e in t.heartSeconds!.entries) '${e.key}': e.value,
            }),
    };
    // Not "INSERT OR REPLACE": that deletes the old row first, and with it the
    // track and the health samples.
    final updated = await db.update(
      'tours',
      row,
      where: 'id = ?',
      whereArgs: [t.id],
    );
    if (updated == 0) await db.insert('tours', row);
  }

  @override
  Future<void> append(
    String tourId, {
    List<TrackPoint> track = const [],
    List<HealthSample> health = const [],
  }) async {
    if (track.isEmpty && health.isEmpty) return;
    await _db.transaction((txn) => _append(txn, tourId, track, health));
  }

  Future<void> _append(
    Transaction txn,
    String tourId,
    List<TrackPoint> track,
    List<HealthSample> health,
  ) async {
    final batch = txn.batch();
    for (final t in track) {
      batch.insert('track_points', {
        'tour_id': tourId,
        'time_ms': t.time.millisecondsSinceEpoch,
        'lat': t.lat,
        'lon': t.lon,
        'elevation': t.elevation,
        'speed': t.speed,
        'accuracy': t.accuracy,
        'power': t.power,
      });
    }
    for (final s in health) {
      batch.insert('health_samples', {
        'tour_id': tourId,
        'kind': s.kind.name,
        'time_ms': s.time.millisecondsSinceEpoch,
        'end_ms': s.end?.millisecondsSinceEpoch,
        'value': s.value,
        'source': s.source,
      });
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> replaceHealth(String tourId, List<HealthSample> samples) =>
      _db.transaction((txn) async {
        await txn.delete(
          'health_samples',
          where: 'tour_id = ?',
          whereArgs: [tourId],
        );
        await _append(txn, tourId, const [], samples);
      });

  @override
  Future<void> insert(TourData data) => _db.transaction((txn) async {
    await _saveTour(txn, data.tour);
    await _append(txn, data.tour.id, data.track, data.health);
  });

  @override
  Future<void> deleteTour(String id) =>
      _db.delete('tours', where: 'id = ?', whereArgs: [id]);

  @override
  Future<List<PlannedRoute>> routes() async => [
    for (final row in await _db.query(
      'planned_routes',
      orderBy: 'created_ms DESC',
    ))
      PlannedRoute.fromJson(
        jsonDecode(row['json'] as String) as Map<String, dynamic>,
      ),
  ];

  @override
  Future<void> saveRoute(PlannedRoute route) => _db.insert('planned_routes', {
    'id': route.id,
    'created_ms': route.created.millisecondsSinceEpoch,
    'json': jsonEncode(route.toJson()),
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<void> deleteRoute(String id) =>
      _db.delete('planned_routes', where: 'id = ?', whereArgs: [id]);

  static DateTime? _time(Object? ms) =>
      ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms as int);

  static Map<int, int>? _heartSeconds(String? json) => json == null
      ? null
      : {
          for (final e in (jsonDecode(json) as Map<String, dynamic>).entries)
            int.parse(e.key): e.value as int,
        };

  static Tour _tour(Map<String, Object?> r) => Tour(
    id: r['id'] as String,
    name: r['name'] as String,
    sport: Sport.parse(r['sport'] as String),
    start: _time(r['start_ms'])!,
    end: _time(r['end_ms']),
    distance: r['distance_m'] as double,
    moving: Duration(milliseconds: r['moving_ms'] as int),
    ascent: r['ascent_m'] as double,
    averageHeartRate: r['average_heart_rate'] as double?,
    maxHeartRate: r['max_heart_rate'] as double?,
    energy: r['energy_kcal'] as double?,
    maxSpeed: r['max_speed'] as double?,
    bike: BikeKind.values.asNameMap()[r['bike']],
    note: r['note'] as String? ?? '',
    favorite: r['favorite'] == 1,
    indoor: r['indoor'] == 1,
    power: r['power'] as double?,
    pauses: [
      for (final p in jsonDecode(r['pauses'] as String? ?? '[]') as List)
        Pause(_time(p[0])!, _time(p[1])),
    ],
    outline: switch (r['outline']) {
      final String json => [
        for (final p in jsonDecode(json) as List)
          LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
      ],
      _ => null,
    },
    heartSeconds: _heartSeconds(r['heart_seconds'] as String?),
  );
}
