/// Addresses and limits of the public services. Everything that talks to the
/// internet is listed here, so a service can be swapped in one place.
library;

import 'language.dart';

const appVersion = '1.12.1';

/// Identifies the app to the map and routing services, as their usage
/// policies ask for.
const userAgent = 'OpenHikeAndBike/$appVersion';

const tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const lightStyleUrl = 'https://tiles.openfreemap.org/styles/liberty';
const darkStyleUrl = 'https://tiles.openfreemap.org/styles/dark';
String get vectorMapAttribution => 'OpenFreeMap © OpenMapTiles $mapAttribution';

String get mapAttribution =>
    tr('© OpenStreetMap-Mitwirkende', '© OpenStreetMap contributors');

final brouterUrl = Uri.parse('https://brouter.de/brouter');
final brouterProfileUrl = Uri.parse('https://brouter.de/brouter/profile');
final photonUrl = Uri.parse('https://photon.komoot.io/api/');
final photonReverseUrl = Uri.parse('https://photon.komoot.io/reverse');

/// The second one is asked when the first is busy.
final overpassUrls = [
  Uri.parse('https://overpass-api.de/api/interpreter'),
  Uri.parse('https://overpass.private.coffee/api/interpreter'),
];

/// Texts, places with an article, and pictures along ready-made tours.
Uri wikipediaUrl(Language language) =>
    Uri.https('${language.code}.wikipedia.org', '/w/api.php');
final commonsUrl = Uri.parse('https://commons.wikimedia.org/w/api.php');
final wikidataUrl = Uri.parse('https://www.wikidata.org/w/api.php');

const networkTimeout = Duration(seconds: 25);

/// Runs the app with simulated sensors: `--dart-define=DEMO=true`.
const demoMode = bool.fromEnvironment('DEMO');

/// Speed-up of the simulated ride in demo mode.
const demoSpeed = int.fromEnvironment('DEMO_SPEED', defaultValue: 1);
