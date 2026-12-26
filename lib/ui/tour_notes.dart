import '../language.dart';
import '../logic/given_tour.dart';
import '../models.dart';
import 'format.dart';

/// What the user should know about a ready-made tour before the start.
/// [known] are the metres of [route] with details, null as long as they are
/// not looked up. [problem] tells why there are not more.
List<String> notesOn(
  GivenTour tour,
  PlannedRoute route, {
  double? known,
  String? problem,
}) {
  final unknown = known == null ? 0.0 : route.distance - known;
  return [
    if (route.grade == 3)
      tr(
        'Mit Stellen der Schwierigkeit T3: anspruchsvolles Bergwandern, '
            'Trittsicherheit nötig.',
        'With parts of difficulty T3: demanding mountain hiking, you '
            'need to be sure-footed.',
      ),
    if (route.grade > 3)
      tr(
        'Mit Stellen der Schwierigkeit T${route.grade}: Alpinwandern, nur mit '
            'Erfahrung im Hochgebirge.',
        'With parts of difficulty T${route.grade}: alpine hiking, only '
            'with experience in high mountains.',
      ),
    if (tour.gaps.isNotEmpty)
      tr(
        'Der Weg hat Lücken. Dort ist die Linie gerade.',
        'The route has gaps. There the line is straight.',
      ),
    if (tour.missing > 1000)
      tr(
        '${formatDistance(tour.missing)} des Wegs hängen nicht mit dem Rest '
            'zusammen und fehlen hier.',
        '${formatDistance(tour.missing)} of the route are not '
            'connected to the rest and are missing here.',
      ),
    if (unknown > 500)
      tr(
        '${known == 0 ? 'Es ist nur die Linie bekannt' : 'Für ${formatDistance(unknown)} ist nur die Linie bekannt'}: '
            'Hinweise kommen ${known == 0 ? '' : 'dort '}aus den Kurven'
            '${tour.sport == Sport.hiking ? ', und die Schwierigkeit ist unbekannt' : ''}.'
            '${problem == null ? '' : ' $problem'}',
        '${known == 0 ? 'Only the line is known' : 'For ${formatDistance(unknown)} only the line is known'}: '
            'directions ${known == 0 ? '' : 'there '}come from the '
            'bends'
            '${tour.sport == Sport.hiking ? ', and the difficulty is unknown' : ''}.'
            '${problem == null ? '' : ' $problem'}',
      ),
  ];
}
