import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../language.dart';
import '../logic/analysis.dart';
import '../logic/effort.dart';
import '../models.dart';

/// Whether the app is light or dark.
enum Appearance {
  system('Wie Handy', 'System'),
  light('Hell', 'Light'),
  dark('Dunkel', 'Dark');

  const Appearance(this._german, this._english);
  final String _german;
  final String _english;
  String get label => tr(_german, _english);
}

/// Which map is shown.
enum MapKind {
  vector,
  classic;

  String get label => switch (this) {
    vector => tr('Neu', 'New'),
    classic => tr('Klassisch', 'Classic'),
  };

  String get description => switch (this) {
    vector => tr(
      'Gestochen scharf, mit hervorgehobenen Rad- und Wanderwegen',
      'Crisp, with highlighted cycle paths and hiking trails',
    ),
    classic => tr(
      'Fertige Kartenbilder von OpenStreetMap',
      'Ready-made map pictures from OpenStreetMap',
    ),
  };
}

/// Choices and body data of the user. They stay on the phone.
class UserSettings extends ChangeNotifier {
  /// Null follows the phone.
  Language? chosenLanguage;

  Appearance appearance = Appearance.system;

  /// In a browser, dialogs above the new map would not get any clicks.
  MapKind map = kIsWeb ? MapKind.classic : MapKind.vector;

  /// Whether the live heart rate goes on with the screen off or the app closed.
  bool backgroundPulse = true;

  /// The sport chosen last.
  Sport sport = Sport.cycling;

  /// Whether the planned route is for the smart trainer.
  bool indoor = false;

  int? birthYear;
  Sex sex = Sex.unknown;

  /// Centimetres.
  int? height;

  /// Measured maximum heart rate, null when only the age is known.
  int? measuredMaxHeartRate;

  /// Watts the user can hold for about an hour, null when unknown.
  int? thresholdPower;
  static const usualThreshold = 200;

  /// The bike used last. Each tour remembers its own.
  BikeKind bike = BikeKind.trekking;

  /// Kilograms, for the kinds that differ from the usual weight.
  Map<BikeKind, double> bikeWeights = const {};

  /// All entries, oldest first.
  List<BodyWeight> weights = const [];

  double? get weight => weights.lastOrNull?.kilograms;

  /// The maximum heart rate for the zones, null when nothing is known.
  int? get maxHeartRate =>
      measuredMaxHeartRate ??
      switch (birthYear) {
        final year? => estimatedMaxHeartRate(DateTime.now().year - year),
        null => null,
      };

  /// The body data at the time of [tour], with its bike. A tour before the
  /// first weight entry uses that first entry.
  Body bodyFor(Tour tour) {
    final entry =
        weights.where((w) => !w.time.isAfter(tour.start)).lastOrNull ??
        weights.firstOrNull;
    final kind = tour.bike ?? bike;
    return Body(
      weight: entry?.kilograms,
      age: birthYear == null ? null : tour.start.year - birthYear!,
      sex: sex,
      bike: kind,
      bikeWeight: bikeWeights[kind],
    );
  }

  /// Calories of a tour: measured, or estimated from the body data.
  ({double kilocalories, bool estimated})? energyOf(Tour tour) {
    if (tour.energy case final e?) return (kilocalories: e, estimated: false);
    final e = estimateEnergy(tour, bodyFor(tour));
    return e == null ? null : (kilocalories: e, estimated: true);
  }

  /// Also after the user has changed the language of the phone.
  void applyLanguage() {
    final wanted = chosenLanguage ?? Language.ofPhone;
    if (wanted == language) return;
    language = wanted;
    notifyListeners();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    chosenLanguage = Language.values.asNameMap()[prefs.getString('language')];
    language = chosenLanguage ?? Language.ofPhone;
    appearance =
        Appearance.values.asNameMap()[prefs.getString('appearance')] ??
        Appearance.system;
    map = MapKind.values.asNameMap()[prefs.getString('map')] ?? map;
    backgroundPulse = prefs.getBool('backgroundPulse') ?? true;
    sport = Sport.parse(prefs.getString('sport'));
    indoor = prefs.getBool('indoor') ?? false;
    birthYear = prefs.getInt('birthYear');
    sex = Sex.values.asNameMap()[prefs.getString('sex')] ?? Sex.unknown;
    height = prefs.getInt('height');
    measuredMaxHeartRate = prefs.getInt('maxHeartRate');
    thresholdPower = prefs.getInt('thresholdPower');
    bike =
        BikeKind.values.asNameMap()[prefs.getString('bike')] ??
        BikeKind.trekking;
    bikeWeights = {
      for (final kind in BikeKind.values)
        kind: ?prefs.getDouble('bikeWeight.${kind.name}'),
    };
    weights = [
      for (final w in jsonDecode(prefs.getString('weights') ?? '[]') as List)
        BodyWeight(
          DateTime.fromMillisecondsSinceEpoch(w[0] as int),
          (w[1] as num).toDouble(),
        ),
    ];
    notifyListeners();
  }

  /// Changes values with [change] and saves everything.
  Future<void> update(void Function(UserSettings) change) async {
    change(this);
    language = chosenLanguage ?? Language.ofPhone;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    Future<void> number(String key, num? value) => switch (value) {
      null => prefs.remove(key),
      final int v => prefs.setInt(key, v),
      final double v => prefs.setDouble(key, v),
    };
    await switch (chosenLanguage) {
      null => prefs.remove('language'),
      final chosen => prefs.setString('language', chosen.name),
    };
    await prefs.setString('appearance', appearance.name);
    await prefs.setString('map', map.name);
    await prefs.setBool('backgroundPulse', backgroundPulse);
    await prefs.setString('sport', sport.name);
    await prefs.setBool('indoor', indoor);
    await number('birthYear', birthYear);
    await prefs.setString('sex', sex.name);
    await number('height', height);
    await number('maxHeartRate', measuredMaxHeartRate);
    await number('thresholdPower', thresholdPower);
    await prefs.setString('bike', bike.name);
    for (final kind in BikeKind.values) {
      await number('bikeWeight.${kind.name}', bikeWeights[kind]);
    }
    await prefs.setString(
      'weights',
      jsonEncode([
        for (final w in weights) [w.time.millisecondsSinceEpoch, w.kilograms],
      ]),
    );
  }

  Future<void> chooseSport(Sport value) => update((s) => s.sport = value);

  Future<void> chooseIndoor(bool value) => update((s) => s.indoor = value);

  Future<void> chooseBike(BikeKind value) => update((s) => s.bike = value);

  /// Adds entries to the weight log. There is one per day, and a later entry
  /// replaces an earlier one.
  Future<void> addWeights(Iterable<BodyWeight> entries) => update((s) {
    final byDay = <DateTime, BodyWeight>{};
    final all = [...s.weights, ...entries]
      ..sort((a, b) => a.time.compareTo(b.time));
    for (final w in all) {
      byDay[DateTime(w.time.year, w.time.month, w.time.day)] = w;
    }
    s.weights = byDay.values.toList();
  });

  Future<void> removeWeight(BodyWeight entry) =>
      update((s) => s.weights = s.weights.where((w) => w != entry).toList());
}
