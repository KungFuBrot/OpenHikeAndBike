# Development

## Structure

| Folder | Content |
|---|---|
| `lib/models.dart` | Tours, track points, health samples, planned routes |
| `lib/logic/` | Calculations without Flutter: distances, statistics, route tracking, analysis |
| `lib/services/` | Health Connect, Bluetooth sensor, GPS, routing. Each sensor has an interface, so tests and the demo can replace it. |
| `lib/data/` | SQLite storage, GPX and JSON files |
| `lib/controllers/` | State of the live view, recording, navigation and tour list |
| `lib/ui/` | Screens |
| `lib/demo/` | Simulated sensors |
| `assets/routing/` | Rules for bike routes |

## Decisions

**The old name inside.** The app was called OpenFitBike until version 1.8. Android tells apps apart by their id, so `io.github.kungfubrot.openfitbike` stays: with another one the update would be a second app without the tours. The names of the package, the database, the signing key and the format mark in exported files stay for the same reason, so old files and old versions still work.

**Tours from GPX files.** An opened file is kept as a `PlannedRoute` whose id is made of its name and its line. So the same file never shows up twice, and no change of the database was needed. First only the line is saved. The turns and the ground follow once BRouter has answered, and from then on the tour opens without a network. A part of it or the other direction is only saved on request.

**Files from other apps.** `ShareActivity` takes GPX files from Android's share sheet and from "Open with". Android starts it inside the other app's task, so it only reads the files and brings the app to the front the way its icon does. The Dart code takes the files when it is ready (`PhoneSystem.receiveFiles`), which also works when they start the app. Many apps name a general type for GPX, so the app offers itself for unknown files too and says when one is no GPX file.

**Doing a tour again.** `GivenTour.repeat` makes a ready-made tour of the recorded track. The planning page then treats it like any other: it looks up turns, and it can be saved there. A pause that led more than 50 m elsewhere leaves a gap.

**Two languages.** Each text stands in the code in both languages, `tr('Karte', 'Map')`, so a missing one is a compile error and no key has to be looked up. The names of enums work the same way. `language` in `lib/language.dart` is the language in use: the user's choice, or German on a German phone and English on any other. It also picks the names on the map, the search for places and the Wikipedia, with its own words for what is worth seeing. In English a way without an English article shows its German one. Names that are saved, like "Bike tour", keep the language they were made in. Only the privacy text is in Android's `strings.xml`, because Health Connect opens it without the app.

**Any tracker.** The app reads Health Connect and the standard Bluetooth heart rate profile, so it does not know or care which tracker it is. It shows the model that Health Connect names for the newest value of the body, together with the app that wrote it (`HealthOrigin`). Steps can come from the phone, so they only count when there is nothing else. Without access to Health Connect, the live page says that no tracker is connected, hides its values and offers the connection. The same goes for a Health Connect that is connected but empty.

**Two sources for the heart rate.** The app of a tracker writes to Health Connect only after a sync, and Google documents no schedule for that. So Health Connect cannot be the live source. A Fitbit can share its heart rate over the standard Bluetooth heart rate profile ([Google's guide](https://support.google.com/googlehealth/answer/14236705)), and the app uses that. In a tour the Bluetooth values win, and Health Connect fills the gaps.

**A tracker that nobody wears.** Bluetooth has a bit for skin contact, but a sensor need not support it. Without contact, some send zeros and some nothing at all. So after ten seconds without a heart rate the state becomes `notWorn` when the sensor says so, and otherwise `noPulse`, which the app words as a guess. A silent sensor is connected anew now and then, and the state stays as it is meanwhile. What a Fitbit Air sends is not known: neither Google's help nor the forum tells (searched on 2026-12-25). A sensor that goes on sending made-up values cannot be noticed. Health Connect does not tell whether a tracker is worn, so there the live page only says that the last heart rate is more than two hours old.

**Late data.** The app reads Health Connect for the time of a tour when it ends, at every app start for tours of the last two days, and on request. A later read never removes data that is already saved.

**Read only.** The app writes nothing into Health Connect.

**One screen for the way.** `FocusScreen` serves recording, navigation, or both at once, and opens by itself. Everything else rests below it. Going back leaves it running, and `RunningBar` leads there again from every page. The height profile comes from the route when its heights are known: BRouter sends them, GPX files often have them, and the user is marked by the metres travelled along the route. Otherwise it grows from GPS while riding. Routes saved before version 1.9 have no heights. Ending the recording also ends the navigation.

**Indoor rides.** Everything from [VeloRoom](https://github.com/KungFuBrot/VeloRoom) is written anew in Dart, because the WebView of Android has no Bluetooth for web pages. Loops, physics and road use the same numbers, and the tests compare them. `IndoorRide` moves a `VirtualBike` ten times a second and hands a position every second to the `Recorder`, which treats it like GPS. So pauses, saving, recovery after a crash and the summary needed nothing new. The loops lie nowhere on earth: their points are around 0° N, 0° E, and `isNowhere` keeps them off the map. A planned route is brought to steps of about 10 m and smoothed, because height models have steps and real corners would throw the picture around.

**The smart trainer.** `FtmsTrainer` speaks the standard fitness machine profile: one command at a time, waiting for the answer, and only the newest of each kind. Searching shares `Bluetooth.scan` with the heart rate sensor, because Android runs only one scan at a time. A search in the background gives way to one the user waits for. The notification of `PulseService` also keeps an indoor ride going while the user is in another app.

**Measured power.** It is part of the track point (`TrackPoint.power`), also in exported files, and its mean is part of the tour. Tours with it need no estimate. Calories come from it too: at an efficiency of about 24 %, a kilojoule on the pedals costs a kilocalorie.

**Charts.** The app draws them itself (`chart.dart`, `bar_chart.dart`, `cockpit.dart`), without a package. The curve is smooth but never leaves the range between two measured values (`SmoothLine`), so it shows no peak that nobody measured. Scales and curve are calculated once per size and reused for every frame of an animation. On the focus screen an animation answers a new value and then rests. Only the beating heart, the sign close to a turn, the confetti at the destination and the virtual road indoors run on their own. All of them stop when the phone is set to reduce motion.

**Pauses.** A tour stores its pauses (`Pause`), and no number counts them: time, distance, climbs, heart rate, calories and power are calculated stretch by stretch (`Pauses.split`). The charts close up the gap, and the map leaves it open. The start of a pause is saved at once, so a crash does not turn it into riding. A tour ended in a pause ends where the pause began. During a pause GPS goes on, so that the map stays right and the app can tell when somebody rides on and has forgotten the pause. In GPX a pause is the gap between two track segments. Other apps also use that for lost GPS, so the import takes it as a pause only in the app's own files.

**Running without the screen.** GPS runs in geolocator's foreground service, the live heart rate in the app's own (`PulseService`). Both show a notification, which Android demands. The Flutter engine belongs to the app and not to its screen (`AppEngine`): during a tour, navigation or live heart rate it goes on when the app is swiped away. Otherwise it ends with the screen. Some makers of phones stop apps anyway, so the app offers to ask Android for an exception from battery saving. Data is saved every five seconds, and the next start saves a tour that was cut off.

**Google Health has to be told to share.** It writes to Health Connect only after it was set up there. Its [help page](https://support.google.com/googlehealth/answer/14506680) lists what it writes: no oxygen, no active calories and no blood pressure (read on 2026-12-24). `HealthCheckScreen` shows for each kind whether the permission, the data or the reading is the problem.

**Preferring cycle paths.** BRouter's own `trekking` profile rates a residential street nearly as good as a cycle path (1.1 to 1.0), counts sett paving as smooth and does not know the kind of bike. So the app brings its own rules, `assets/routing/bike.brf`, made from `trekking` (MIT licence). A kilometre of cycle path costs 1, a quiet street 2.1, a main road 3.4 to 7. Bad ground costs extra, depending on the bike (`RoutingService._ground`). The app hands the file to BRouter when the first route is planned, and again when BRouter has forgotten it. If BRouter refuses, the app takes the better answer of two standard profiles. With the switch off it uses `fastbike`. Measured on 2026-12-24 for a trekking bike, share of cycle path or lane / main road without either:

| Route | `trekking` | Own rules | Longer by |
|---|---|---|---|
| Berlin, short | 61 % / 22 % | 73 % / 0 % | 0.3 km |
| Berlin, across | 89 % / 1 % | 85 % / 0 % | 0.5 km |
| Hamburg | 85 % / 6 % | 92 % / 0 % | 0.6 km |
| Munich | 71 % / 1 % | 71 % / 1 % | 0 km |
| Cologne | 78 % / 1 % | 90 % / 0 % | 0.3 km |
| Countryside near Göttingen | 45 % / 8 % | 44 % / 4 % | 0.2 km |

Across Berlin the share falls because painted lanes give way to paths of their own: those rise from 62 to 66 %. In Hamburg they rise from 40 to 57 %.

**Colours on the route.** BRouter names the OpenStreetMap tags of every piece of the way. `ways.dart` turns them into five kinds of way and five kinds of ground. A path beside the road counts as a cycle path, a painted lane does not. The colours were checked for colour blindness.

**Hiking.** Uses BRouter's `hiking-mountain` profile, limited to SAC scale T2, so without exposed paths. With the switch on, `path_preference` is 20. On three test routes that raised the share of footpaths from 57 to 85 % (Brocken), 52 to 71 % (Bastei) and 97 to 98 % (Grunewald). BRouter's walking times are optimistic, so the app calculates them after DIN 33466, without breaks. On a hike, slower movement still counts as moving.

**Heart rate zones.** Five zones from 50 % of the maximum heart rate up, in steps of 10 %. The maximum is a measured value or estimated as 208 - 0.7 x age (Tanaka 2001). Each tour stores the seconds per heart rate instead of the zones, so a new maximum also corrects old tours.

**Calories.** Measured values from Health Connect go first. Without them the app estimates, and marks the number with ≈. With a heart rate for at least half of the tour it uses the formula of [Keytel et al. 2005](https://pubmed.ncbi.nlm.nih.gov/15966347/). Otherwise it uses the speed (Compendium of Physical Activities) on the bike, and the walking equation of the American College of Sports Medicine on a hike. Estimates are calculated for display and not stored, so new body data also corrects old tours. Each tour uses the weight of its time.

**Power on the pedals.** Rolling resistance, air drag, climbing and acceleration, over stretches of 30 s, divided by 0.96 for the drivetrain. Drag and rolling values per kind of bike are assumptions (`BikeKind` in `lib/logic/effort.dart`). Wind, drafting and the surface are unknown. GPS heights are averaged over 300 m, because an error of one metre in 30 s is already 30 W. In a test with simulated height errors the mean stayed within 15 % below and 25 % above the right value. No estimate for e-bikes.

**History of health values.** Each value has its own page (`HealthValueScreen`), read from Health Connect when it opens and not stored. Health Connect gives an app only data from 30 days before the permission was granted, so 90 days fill up over time. Values of a night count for the day of waking up, and the live page shows their mean.

**What is usual.** `health_info.dart` holds the texts and ranges. Resting heart rate, HRV, breathing rate and skin temperature are compared with your own last 30 days: mean ± 1.5 standard deviations, at least a small width per kind. That rule is the app's own. General ranges and advice come from [MedlinePlus](https://medlineplus.gov/ency/article/002341.htm) (pulse, body temperature), [Google Health](https://support.google.com/googlehealth/answer/14236917) (breathing rate, oxygen at night, influences), the [ESC guidelines 2024](https://academic.oup.com/eurheartj/article/45/44/4682/7823549) (blood pressure), the [National Sleep Foundation](https://www.thensf.org/how-many-hours-of-sleep-do-you-really-need/) (sleep), the FRIEND registry (VO₂max on a bike, 50th percentile) and [Ding et al. 2025](https://pubmed.ncbi.nlm.nih.gov/40713949/) (steps).

**Colour of the heart rate.** From blue over green, yellow and orange to red, over parts of the maximum heart rate (`heart_colors.dart`). The same colours stand for the zones. The number is always next to it.

**Two maps.** `RideMap` shows the vector map (`VectorMap`, MapLibre with OpenFreeMap) or the classic one (`ClassicMap`, flutter_map with pictures from OpenStreetMap). The classic one is the way out if a phone has trouble with the new one, and it is what the widget tests use, because they have no map engine. `map_style.dart` prepares the downloaded style: names in the language of the app, highlighted ways, brighter night colours and the app's own layers. Styles are stored for a week, so the way also shows without internet.

**Maps open calmly.** A map used to open on the whole country, jump when GPS answered, and could shake while the panel below changed its size. Now it waits for a position (`OpensHere`): the one the phone knows, if younger than ten minutes, otherwise up to four seconds for GPS. `VectorMap` stays covered until its first picture is complete. In the first seconds phones report rough positions from the mobile network. Those move neither the map nor its direction (`isMovement`), and a big turn counts only when the next position confirms it (`SteadyHeading`). Nothing around a map changes its size gradually, because Android has to rebuild the map's surface for every step.

**Swiping between the tabs.** On a map a finger moves the map, so there the swipe works above and below it. A chart keeps the finger too, to read its values. A map is created only when its tab stands still (`TabAtRest`), because that blocks the display for a moment.

**Java 21.** maplibre_gl asks for it but uses nothing newer than Java 17. `android/build.gradle.kts` compiles it for 17. Try to remove that part after an update of the package.

**Sleep.** The tracker recognises sleep and its stages, and its app passes them on. The app's index from 0 to 100 has up to 50 points for the duration (none for 4 h, full for 7.5 h), 25 for deep and REM sleep (15 to 40 % of the sleep) and 25 for calm (70 to 92 % of the time in bed asleep). These limits are a rule of thumb. The page shows the points of each part.

**Live HRV.** Some sensors send the times between heartbeats along with the heart rate. Then the app calculates the RMSSD of the last five minutes. Whether the Fitbit Air does is not tested yet.

**Steps on a hike** come from the step counter of the phone. Samples the app measured itself are never replaced by a later read of Health Connect.

**The bike belongs to the tour.** The kind of bike changes the power estimate a lot: 25 km/h on the flat take about 105 W on a road bike and 193 W on a mountain bike.

**Places in between.** BRouter gets all points in one request. The app then finds where the route passes each place, so the navigation knows which ones are still ahead. After leaving the route, only those stay in the new one. A new place goes where it costs the smallest detour, and can be dragged elsewhere.

**Ready-made tours.** A GPX file or a signposted way from OpenStreetMap keeps its line (`GivenTour`), while a planned route may change on the way. The list and the lines come from the public Overpass server. Its [rules](https://dev.overpass-api.de/overpass-doc/en/preface/commons.html) are fine with few users, but an app for the general public needs a server of its own. The public one often turns down a request and takes the next one, so the app asks up to six times with growing pauses, as the server advises, and a second server in between. Some requests wait in a queue for a minute, so the first answer wins. The position is rounded to about a kilometre. Waymarked Trails has cleaner data, but its operator says that the API [was never meant to be public](https://github.com/waymarkedtrails/waymarked-trails-site/issues/496). Komoot gives its API only to partners, and its [terms](https://www.komoot.com/terms-of-service) (1.4) allow taking tours out only with its own export (read on 2026-12-26). So the app does not download from there and takes the exported GPX files instead.

**Choosing a tour.** `TourPreviewScreen` shows the line on the map as soon as it is there, and what BRouter knows about it after that. A finger on the elevation profile marks the place on the map. The planning page needs the same details, so `RoutingService.follow` keeps the last ten answers and shares one that is still on its way. It stops asking once every page that wanted it is closed, so that looking through many tours costs BRouter little. Texts and pictures are a page of their own and are only loaded when the user opens it.

**Texts and pictures of tours.** Only signposted ways have them, because their lines are public. Tours from files and your own ones can begin at home, so nothing about them goes to Wikipedia. `WayFacts` holds what the map data says about a way: description, signs, website, article. In the lists of 2026-12-25 that was something for 45 of 61 trails around the Brocken, 25 of 46 cycle routes in Berlin and 3 of 18 trails near Garmisch. `TourGuide` adds articles with a position at most 500 m beside the way, and photos from Commons taken at most 120 m beside it when the articles have too few. `surroundings.dart` picks up to twelve sights, spread over the way. It leaves out authorities, companies, streets and the like by words in Wikipedia's short descriptions, which is a rule of thumb. A photo without author and licence is never shown.

**Few requests to Wikipedia.** Without contact details in the `User-Agent`, Wikimedia [allows](https://www.mediawiki.org/wiki/Wikimedia_APIs/Rate_limits) about ten requests per minute and address, with them 200 (read on 2026-12-25). The app names no contact, so it asks one after the other, usually needs four to eight requests per tour, waits as long as the answer says, and remembers what it got. Of ways longer than about 80 km only parts are searched. Commons makes thumbnails only in [fixed widths](https://www.mediawiki.org/wiki/Common_thumbnail_sizes).

**Line first, details later.** `stitch` makes one line of the parts of a way, leaves out variants, bridges holes up to 500 m and refuses nets of ways. Most ways are listed in their order. In towns each direction often has its own side of the street, so there it looks for the way through a graph, once for each direction. On 2026-12-24 that worked for 217 of 221 ways around Berlin, Cologne, Garmisch and the Brocken. For turns, climbs and ground the app gives BRouter a place every 250 m and takes each stretch of the answer only if it stays within 35 m of the line. Measured on 2026-12-24: two cycle routes near Garmisch (17 and 25 km) fit everywhere, a trail in the Harz in 31 of 32 stretches, a winding park trail in Berlin in 41 of 47. BRouter turns down parallel requests, so 25 km are asked for at a time and at most 200 km. Everything else keeps the bare line, with turns from its bends. For hikes the page warns from T3 on the SAC scale.

**Leaving a ready-made tour.** The navigation guides to the nearest place ahead and then along the old line (`_backToTour`). Before the tour it leads to its beginning. Near a loop, its last metres do not count until the user has been on it.

**Public services.** Map tiles, search, addresses of points on the map, tours with their texts and pictures, and routing come from free, donation-funded servers. All addresses are in `lib/config.dart`. Fine for personal use. An app store release would need its own servers or a provider.

## Speed

Measured with `flutter test benchmark/screens_benchmark.dart` and a tour of four hours. Debug mode on a computer, so only good for comparing. Not yet measured on a phone.

| | Before | After |
|---|---|---|
| One second of recording | 278 ms | 38 ms |
| Drawing the page of the tour again | 339 ms | 49 ms |

What keeps it fast:

- Tabs open on first use, and hidden tabs rest (`SwipeTabs`, `VisibleBuilder`). Before, all five pages were built again every second.
- The way on the map is simplified to 2 m, and its layer is only rebuilt when points change.
- `TourView` prepares the page of a tour once, for long tours in another isolate.
- Nothing animates all the time during a tour, because that would cost battery. Only the heart on the live page keeps beating, and only while it is visible.
- With reduced motion switched on in Android, the app skips its animations.

## Limits

- Planning, search and new routes need internet. A running navigation continues without it, but only map parts seen before are shown.
- BRouter's public server refuses very long routes. 68 km worked in a test.
- Portrait only.
- In a browser, dialogs above the vector map get no clicks. The demo starts with the classic map for that reason.
- Elevation comes from GPS, so the ascent of a tour is an estimate.
- Health data is excluded from Android's cloud backup, so export all tours before changing phones. The app's own format then also holds the weight log. A single exported tour does not, because it is often given to others.

## Tests

```sh
flutter analyze
flutter test
```

To speed up the simulated ride, add `--dart-define=DEMO_SPEED=4`.

## Release

Published versions are signed with a key outside the repository: `keys/openfitbike/key.properties` in the home folder, with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Android accepts an update only with the same key. Without this file the release build uses the debug key.

1. Raise `version` in `pubspec.yaml` (also the number after `+`) and `appVersion` in `lib/config.dart`.
2. `flutter analyze`, `flutter test`, `flutter build apk --release --target-platform android-arm64`
3. `gh release create v1.2.3 OpenHikeAndBike-1.2.3.apk`

Flutter writes the folder it builds in into the app. So build a release from a fresh clone in a neutral folder such as `C:/src/OpenHikeAndBike`, and check the result with `scripts/check_release.py` of [ActivityFinder](https://github.com/KungFuBrot/ActivityFinder).
