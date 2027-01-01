import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/analysis.dart';
import '../models.dart';
import 'format.dart';

typedef Insight = (IconData, String);

/// What stands out about [tour] next to the earlier ones of the same sport
/// among [all], in words for the user. A record that was broken later is told
/// as one of its time.
List<Insight> insightsOf(Tour tour, Iterable<Tour> all, {int? maxHeartRate}) {
  // A ride on the smart trainer has no wind and no traffic.
  bool isAlike(Tour t) => t.sport == tour.sport && t.indoor == tour.indoor;
  final later = all.where((t) => isAlike(t) && t.start.isAfter(tour.start));
  final earlier = [
    for (final t in all)
      if (isAlike(t) && t.start.isBefore(tour.start) && t.distance > 0) t,
  ]..sort((a, b) => b.start.compareTo(a.start));
  final (one, many) = switch (tour.sport) {
    Sport.cycling when tour.indoor => (
      tr('Indoor-Fahrt', 'indoor ride'),
      tr('Indoor-Fahrten', 'indoor rides'),
    ),
    Sport.cycling => (
      tr('Radtour', 'bike tour'),
      tr('Radtouren', 'bike tours'),
    ),
    Sport.hiking => (tr('Wanderung', 'hike'), tr('Wanderungen', 'hikes')),
  };
  final result = <Insight>[];
  // A record among two or three tours means nothing.
  if (earlier.length >= 3) {
    if (earlier.every((t) => t.distance < tour.distance)) {
      final still = later.every((t) => t.distance <= tour.distance);
      result.add((
        Icons.emoji_events,
        tr(
          '${still ? 'Bisher deine' : 'Damals deine'} längste $one',
          'Your longest $one ${still ? 'so far' : 'at that time'}',
        ),
      ));
    }
    if (tour.ascent >= 50 && earlier.every((t) => t.ascent < tour.ascent)) {
      final still = later.every((t) => t.ascent <= tour.ascent);
      result.add((
        Icons.landscape,
        tr(
          '${still ? 'Bisher deine' : 'Damals deine'} $one mit dem meisten '
              'Anstieg',
          'Your $one with the most ascent ${still ? 'so far' : 'at that time'}',
        ),
      ));
    }
    final last = earlier.take(10);
    final usual =
        last.fold(0.0, (sum, t) => sum + t.averageSpeed) / last.length;
    final faster = tour.averageSpeed - usual;
    if (tour.averageSpeed > 0 && faster.abs() * 3.6 >= 0.5) {
      result.add((
        Icons.speed,
        tr(
          'Im Schnitt ${formatSpeed(faster.abs())} '
              '${faster > 0 ? 'schneller' : 'langsamer'} als auf den '
              '${last.length} $many davor',
          'On average ${formatSpeed(faster.abs())} '
              '${faster > 0 ? 'faster' : 'slower'} than on the ${last.length} '
              '$many before',
        ),
      ));
    }
  }
  if (_mainZone(tour, maxHeartRate) case final text?) {
    result.add((Icons.favorite, text));
  }
  return result;
}

/// The zone with the most time, and what it is good for.
String? _mainZone(Tour tour, int? maxHeartRate) {
  final seconds = tour.heartSeconds;
  if (maxHeartRate == null || seconds == null) return null;
  final times = timeInZones(seconds, maxHeartRate);
  final total = times.fold(0, (sum, t) => sum + t.inSeconds);
  // Shorter says nothing about the training.
  if (total < 300) return null;
  final zone = HeartZone.values.reduce(
    (a, b) => times[b.index] > times[a.index] ? b : a,
  );
  final share = (100 * times[zone.index].inSeconds / total).round();
  final effect = switch (zone) {
    HeartZone.below || HeartZone.veryLight => tr(
      'locker und gut zur Erholung',
      'easy and good for recovery',
    ),
    HeartZone.light => tr(
      'gut für die Grundlagenausdauer',
      'good for basic endurance',
    ),
    HeartZone.moderate => tr('gut für die Ausdauer', 'good for endurance'),
    HeartZone.hard => tr(
      'anstrengend und gut für das Tempo',
      'exhausting and good for your speed',
    ),
    HeartZone.maximum => tr(
      'sehr hart, gönn dir danach Ruhe',
      'very hard, take a rest afterwards',
    ),
  };
  final name = zone == HeartZone.below
      ? tr('unter Zone 1', 'below zone 1')
      : 'in ${zone.title}';
  return tr(
    '$share % der Zeit $name: $effect',
    '$share% of the time $name: $effect',
  );
}
