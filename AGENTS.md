# Working on OpenHikeAndBike

Android app in Flutter 3.50 for hiking and cycling. The project lies in the root of the repository.

## Read first, only what you need

- [docs/SPEC.md](docs/SPEC.md): what it is for, and decisions that stand
- [docs/development.md](docs/development.md): structure, why things are built the way they are, speed, limits, release

## Commands

| Command | Purpose |
| --- | --- |
| `flutter analyze` and `flutter test` | Before every commit |
| `flutter run -d chrome --dart-define=DEMO=true` | Try it in a browser with simulated sensors, `DEMO_SPEED=4` speeds up the ride |
| `flutter test benchmark/screens_benchmark.dart` | Compare the speed of screens |

## Rules

- The old name stays inside: application id `io.github.kungfubrot.openfitbike`, package, database, export format and key folder. Another id would lose the tours on the phone.
- Every text goes through `tr('German', 'English')` from `lib/language.dart`.
- Be gentle with the free servers (BRouter, Overpass, Wikipedia): one request at a time, remember the answers. BRouter turns down about 35 quick requests.
- Do not use the API of Waymarked Trails, it is not meant to be public. Name no contact in the `User-Agent` for Wikimedia.
- Photos only with author and licence.
- The demo shows no real sensors. Say in the release notes what was not tried on a phone.
- When a build fails, read the whole log, its end hides the reason.
- Raise `version` in `pubspec.yaml` (also the number after `+`) and `appVersion` in `lib/config.dart` together.
- There is no website, new versions are GitHub releases. Push and release only after the owner has said yes.
- Signing keys stay outside the repository. Never print or commit them. Without the same key no installed app can be updated.
- No private data in tracked files or packages: no folder paths of a computer, names, addresses or mail. Commit with a GitHub noreply address. Flutter and other build tools write the build folder into the app, so releases are built in a neutral folder and checked with `scripts/check_release.py` of ActivityFinder.
- Docs are English and short. When behaviour changes, update `docs/SPEC.md` in the same change.
