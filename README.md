# OpenHikeAndBike

Android app for hiking and cycling, built with Flutter. Until version 1.8 it was called OpenFitBike. It shows live health data, records tours with GPS, guides along routes and evaluates your training. The app speaks English and German.

**Status:** early version. Map, live heart rate, also with a locked screen, and the values from Health Connect work on a phone with a Fitbit Air. Recording with the screen off is not confirmed there yet.

## Features

- **Live:** heart rate over Bluetooth, coloured by its height. With Health Connect also resting heart rate, HRV, oxygen, breathing rate, temperature, blood pressure, VO₂max, steps and calories. Each value has a page with its history, what it says and what is usual.
- **Sleep:** sleep index with sleep stages over the night. The tracker recognises the sleep, the app reads it from Health Connect.
- **Record:** bike tours and hikes with GPS track and health data, on a hike with live steps. Can be paused. Each bike tour remembers its bike.
- **Focus:** opens when a recording or a navigation starts. One screen with map, next turn, rings for heart rate and speed, your progress on the route and the height profile with your place on it.
- **Tours:** an evaluation opens at the end of each tour and stays in the list: how it compares with earlier tours, map, average and top speed, elevation profile, heart rate zones, calories and a rough estimate of the power on the pedals. Export and import as GPX or as a file with all data.
- **Do it again:** mark tours as favourites and filter by them, add notes, and start a finished tour again with one tap.
- **Plan and navigate:** route from start to destination with places in between, or as a round trip. Choose places by address or on the map. Prefers cycle paths even when the way gets longer, and ground that suits your bike. Colours on the route show the kind of way or the ground. With turn-by-turn guidance.
- **Ready-made tours:** follow a GPX file, or a signposted cycle route or hiking trail nearby. GPX files stay in a list, so you can choose them again. You can also share them with the app from another one, such as Komoot after its GPX export. Each tour opens with its line on the map. Below are distance, time, climbs, the elevation profile and the ground. The app leads you to its beginning and back to its line when you leave it. Signposted ways also have photos, texts and the sights along them, from Wikipedia and Wikimedia Commons.
- **Analysis:** kilometres today, this week, month, year and altogether, distance, time and ascent per week, month or year, and heart rate zones.
- **Body data:** weight log, height, age and bike. Optional, for the estimates. They stay on the phone.
- **Map:** sharp vector map with highlighted cycle paths or trails, tilted while navigating. The classic OpenStreetMap map is a choice in the settings.
- **Dark mode:** follows the phone or your own choice, with a dark map.
- **Languages:** English and German, also for the names on the map and the texts from Wikipedia. Follows the phone or your own choice.

## Install

You need an Android phone with Android 9 or newer (64-bit).

1. On the phone, open the [latest release](https://github.com/KungFuBrot/OpenHikeAndBike/releases/latest) and download the `.apk` file.
2. Open the file. Android asks once whether your browser may install apps: allow it.
3. Tap **Install**. If Play Protect warns about an unknown developer, choose **More details → Install anyway**. The app is not in the Play Store, so Google does not know it.
4. On Android 9 to 13, also install [Health Connect](https://play.google.com/store/apps/details?id=com.google.android.apps.healthdata). Newer versions have it built in.

**Update:** install the newer `.apk` over the old one. Your tours stay. Uninstalling deletes them, so export them first.

## Fitness tracker

Any tracker works. Health data takes two ways into the app, and you can use one or both:

| Way | When it arrives | What the tracker needs |
|---|---|---|
| Bluetooth heart rate | live, every second | It shares its heart rate over Bluetooth, like a chest strap. Watches and bands often need that switched on. |
| Health Connect: sleep, resting heart rate, HRV, steps and more | after the tracker has synced | Its app writes to Health Connect. |

For a Fitbit, both are in Google Health under Connections: your device → Share heart rate, and Partner apps → Sync your favorite health apps → Set up. Tested with a Fitbit Air only.

**No tracker connected?** The live page says so and hides the health data. It also tells when the tracker is connected but not being worn, as far as the tracker lets on.

**Values missing?** Tap "Health Connect" in the settings. It shows what is there of each kind, and which device it comes from. Google Health does not pass on oxygen, active calories and blood pressure.

**Gaps with the screen off?** Tap the Bluetooth icon on the live page and "Let it keep running", so that Android does not stop the app to save battery.

**Who can read the data?** Health Connect keeps it on the phone and asks for each app separately. Under "App permissions" there you can take the access from every other app. OpenHikeAndBike only reads, and sends no health data to the internet.

A tour gets its missing health data from Health Connect later, when the tracker has synced.

## Build it yourself

Needs Flutter 3.50. With the phone connected over USB and USB debugging on:

```sh
flutter build apk --release --target-platform android-arm64
flutter install
```

Your own build has another signature than the published one. Uninstall that one first, and export your tours before.

Try it in a browser with simulated sensors:

```sh
flutter run -d chrome --dart-define=DEMO=true
```

How it works inside: [docs/development.md](docs/development.md). Maps and routes use [OpenStreetMap](https://www.openstreetmap.org/copyright) data, [OpenFreeMap](https://openfreemap.org) with [OpenMapTiles](https://www.openmaptiles.org), [BRouter](https://brouter.de), [Photon](https://photon.komoot.io) and [Overpass](https://overpass-api.de). Texts and photos of tours come from [Wikipedia](https://www.wikipedia.org) (CC BY-SA 4.0) and [Wikimedia Commons](https://commons.wikimedia.org) (author and licence next to each photo).
