# OpenHikeAndBike: specification

What it is supposed to be. How and why it is built that way is in [development.md](development.md). Planned changes are GitHub issues, not part of this file.

## Purpose

One free app for hiking and cycling: live health data, recording, planning, navigation and evaluation. Android 9 or newer, English and German. Works with any fitness tracker, tested with a Fitbit Air only.

## Areas

| Area | Content |
| --- | --- |
| Live | Heart rate over Bluetooth, coloured by its height. Resting heart rate, sleep, steps and more from Health Connect, each with a page of its own |
| Record | Bike tours and hikes with GPS and health data, pauses, the bike of each tour |
| Focus | One screen while recording or navigating: map, next turn, heart rate, speed, height profile |
| Plan and navigate | Route with places in between or as a round trip, by address or on the map, turn by turn |
| Indoor | On a smart trainer with the Bluetooth fitness machine profile, made for the Van Rysel D100. One of the three loops of VeloRoom, or a planned or ready-made route. A virtual road takes the place of the map, with power and zone, gradient, and the place on the whole route. The route sets the resistance, or the trainer holds a target power |
| Ready-made tours | GPX files (also shared from other apps) and signposted routes nearby. First the line on the map, then key numbers, elevation profile and ground |
| Tours | Evaluation after each tour, favourites, notes, doing a tour again, export and import |
| Analysis | Distance, time and ascent per week, month or year, heart rate zones |

## Rules

- Health data stays on the phone. The app only reads from Health Connect and writes nothing into it.
- Health values are only shown when a tracker is connected. The app says when none is connected or when it is not being worn.
- Estimates (calories, power) are marked as such.
- A running tour survives a crash and a closed app.
- A running navigation continues without internet.
- Indoor rides are tours like others, marked as indoor, with the measured power. They only compare with each other. Without a trainer one can try it, and nothing is saved.
- On the trainer the gradient stays within 6 %, the limit of the D100. The display shows the real one.
- A lost trainer is looked for five times, then a button offers to reconnect. The end of a ride takes the resistance away.

## Decisions that stand

- With "prefer cycle paths", longer ways are fine.
- Few explanations on main pages, technical status hidden, details behind a tap.
- Pictures of tours are optional. Slow or missing ones must never hold up planning.
- Modern charts and a lively focus screen, but nothing animates all the time, because of the battery. The virtual road indoors is the exception: it moves while the user rides.
- Tours from Komoot only through its own GPX export, as its terms ask for.

## Limits

- The map, search and routing servers are free and donation-funded. A release in an app store would need its own.
- Portrait only.
- Indoors there is no support for Zwift buttons, which VeloRoom has.
- The smart trainer is only tried with a simulated one so far, not with a real D100.

## Ideas, not decided

- Voice prompts, offline map areas, a local language model that explains values
