# OpenHikeAndBike

Android app for hiking and cycling, built with Flutter. Until version 1.8 it was called OpenFitBike. It shows live health data, records tours with GPS, guides along routes and evaluates your training. The app speaks English and German.

**Status:** early version. Map, live heart rate, also with a locked screen, and the values from Health Connect work on a phone with a Fitbit Air. Recording with the screen off is not confirmed there yet.

## Features

- **Live:** heart rate over Bluetooth, and sleep, resting heart rate, steps and more from Health Connect.
- **Record:** bike tours and hikes with GPS track and health data, with pauses and an evaluation at the end.
- **Focus:** one screen with map, next turn, heart rate, speed and height profile.
- **Plan and navigate:** routes and round trips that prefer cycle paths and suit your bike, with turn-by-turn guidance.
- **Indoor:** ride a virtual road on a smart trainer, along three loops or your own route. Made for the Van Rysel D100.
- **Ready-made tours:** follow a GPX file or a signposted cycle route or hiking trail nearby.
- **Tours and analysis:** favourites, notes, doing a tour again, heart rate zones, export and import.

Everything in detail: [docs/SPEC.md](docs/SPEC.md)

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
