import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/user_settings.dart';
import '../language.dart';
import '../logic/effort.dart';
import '../models.dart';
import '../services.dart';
import 'chart.dart';
import 'format.dart';
import 'health_check_screen.dart';
import 'sensor_sheet.dart';

Future<void> openSettings(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));

/// Opens the settings from an app bar.
class SettingsButton extends StatelessWidget {
  const SettingsButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('Einstellungen und Körperdaten', 'Settings and body data'),
    onPressed: () => openSettings(context),
    icon: const Icon(Icons.settings_outlined),
  );
}

/// Appearance, weight log, body measurements and the bike.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = Services.of(context).settings;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Einstellungen', 'Settings'))),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Title(tr('Darstellung', 'Appearance')),
            SegmentedButton<Appearance>(
              showSelectedIcon: false,
              segments: [
                for (final a in Appearance.values)
                  ButtonSegment(value: a, label: Text(a.label)),
              ],
              selected: {settings.appearance},
              onSelectionChanged: (a) =>
                  settings.update((s) => s.appearance = a.single),
            ),
            const SizedBox(height: 24),
            _Title(tr('Sprache', 'Language')),
            SegmentedButton<Language?>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: null,
                  label: Text(tr('Wie Handy', 'System')),
                ),
                for (final l in Language.values)
                  ButtonSegment(value: l, label: Text(l.label)),
              ],
              selected: {settings.chosenLanguage},
              onSelectionChanged: (l) =>
                  settings.update((s) => s.chosenLanguage = l.single),
            ),
            const SizedBox(height: 24),
            _Title(tr('Karte', 'Map')),
            SegmentedButton<MapKind>(
              showSelectedIcon: false,
              segments: [
                for (final m in MapKind.values)
                  ButtonSegment(value: m, label: Text(m.label)),
              ],
              selected: {settings.map},
              onSelectionChanged: (m) =>
                  settings.update((s) => s.map = m.single),
            ),
            const SizedBox(height: 4),
            Text(
              settings.map.description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            _Title(tr('Gesundheitsdaten', 'Health data')),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.bluetooth),
                    title: Text(tr('Pulssensor', 'Heart rate sensor')),
                    subtitle: StreamBuilder(
                      stream: Services.of(context).sensor.states,
                      builder: (context, _) => Text(
                        Services.of(context).sensor.name ??
                            tr('Keiner verbunden', 'None connected'),
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showSensorSheet(context),
                  ),
                  ListenableBuilder(
                    listenable: Services.of(context).live,
                    builder: (context, _) {
                      final live = Services.of(context).live;
                      return ListTile(
                        leading: const Icon(Icons.watch_outlined),
                        title: const Text('Health Connect'),
                        subtitle: Text(
                          !live.connected
                              ? tr('Nicht verbunden', 'Not connected')
                              : live.tracker?.text ??
                                    tr('Verbunden', 'Connected'),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => openHealthCheck(context),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _Title(tr('Körperdaten', 'Body data')),
            Text(
              tr(
                'Damit schätzt die App Kalorien, Leistung und Pulszonen. Alles '
                    'bleibt auf dem Handy, und jede Angabe ist freiwillig.',
                'The app uses this to estimate calories, power and heart rate '
                    'zones. Everything stays on the phone, and every entry is '
                    'optional.',
              ),
            ),
            const SizedBox(height: 16),
            _Weight(settings),
            const SizedBox(height: 24),
            ..._person(context, settings),
            const SizedBox(height: 24),
            ..._bike(context, settings),
          ],
        ),
      ),
    );
  }

  List<Widget> _person(BuildContext context, UserSettings settings) => [
    const _Title('Person'),
    _NumberField(
      label: tr('Größe', 'Height'),
      unit: 'cm',
      value: settings.height,
      low: 100,
      high: 230,
      onChanged: (v) => settings.update((s) => s.height = v?.round()),
    ),
    _NumberField(
      label: tr('Geburtsjahr', 'Year of birth'),
      value: settings.birthYear,
      low: DateTime.now().year - 110,
      high: DateTime.now().year - 5,
      onChanged: (v) => settings.update((s) => s.birthYear = v?.round()),
    ),
    _NumberField(
      label: tr('Gemessener Maximalpuls', 'Measured maximum heart rate'),
      unit: 'bpm',
      helper: tr(
        'Nur wenn bekannt. Sonst schätzt ihn die App aus dem Alter.',
        'Only if you know it. Otherwise the app estimates it from your age.',
      ),
      value: settings.measuredMaxHeartRate,
      low: 100,
      high: 230,
      onChanged: (v) =>
          settings.update((s) => s.measuredMaxHeartRate = v?.round()),
    ),
    _NumberField(
      label: tr('Schwellenleistung', 'Threshold power'),
      unit: 'W',
      helper: tr(
        'Was du etwa eine Stunde treten kannst. Färbt die Zonen auf dem '
            'Rollentrainer. Leer: ${UserSettings.usualThreshold} W',
        'What you can hold for about an hour. Colours the zones on the smart '
            'trainer. Empty: ${UserSettings.usualThreshold} W',
      ),
      value: settings.thresholdPower,
      low: 60,
      high: 500,
      onChanged: (v) => settings.update((s) => s.thresholdPower = v?.round()),
    ),
    const SizedBox(height: 4),
    DropdownMenu<Sex>(
      key: ValueKey(settings.sex),
      label: Text(tr('Geschlecht', 'Sex')),
      helperText: tr(
        'Die Kalorienformel unterscheidet danach.',
        'The formula for calories depends on it.',
      ),
      expandedInsets: EdgeInsets.zero,
      requestFocusOnTap: false,
      initialSelection: settings.sex,
      dropdownMenuEntries: [
        for (final s in Sex.values) DropdownMenuEntry(value: s, label: s.label),
      ],
      onSelected: (v) => settings.update((s) => s.sex = v!),
    ),
  ];

  List<Widget> _bike(BuildContext context, UserSettings settings) => [
    _Title(tr('Fahrrad', 'Bike')),
    DropdownMenu<BikeKind>(
      key: ValueKey(settings.bike),
      label: Text(tr('Zuletzt benutzt', 'Used last')),
      helperText: settings.bike.hasMotor
          ? tr(
              'Mit Motor lässt sich deine Leistung nicht schätzen.',
              'With a motor your power cannot be estimated.',
            )
          : tr(
              'Beim Start und in jeder Tour kannst du ein anderes wählen.',
              'You can choose another one at the start and in every tour.',
            ),
      expandedInsets: EdgeInsets.zero,
      requestFocusOnTap: false,
      initialSelection: settings.bike,
      dropdownMenuEntries: [
        for (final b in BikeKind.values)
          DropdownMenuEntry(value: b, label: b.label),
      ],
      onSelected: (v) => settings.update((s) => s.bike = v!),
    ),
    const SizedBox(height: 16),
    _NumberField(
      key: ValueKey(('weight', settings.bike)),
      label: tr(
        'Gewicht ${settings.bike.label} mit Gepäck',
        'Weight of ${settings.bike.label} with luggage',
      ),
      unit: 'kg',
      helper: tr(
        'Leer lassen für den üblichen Wert '
            '(${formatNumber(settings.bike.weight)} kg)',
        'Leave empty for the usual value '
            '(${formatNumber(settings.bike.weight)} kg)',
      ),
      decimals: true,
      value: settings.bikeWeights[settings.bike],
      low: 4,
      high: 80,
      onChanged: (v) => settings.update(
        (s) => s.bikeWeights = {
          for (final e in s.bikeWeights.entries)
            if (e.key != s.bike) e.key: e.value,
          s.bike: ?v,
        },
      ),
    ),
  ];
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

/// Reads a number as people type it here, with a comma or a point.
double? parseNumber(String text) =>
    double.tryParse(text.trim().replaceAll(',', '.'));

final _digits = FilteringTextInputFormatter.digitsOnly;
final _decimal = FilteringTextInputFormatter.allow(RegExp('[0-9.,]'));

/// Saves every valid input at once. An empty field removes the value.
class _NumberField extends StatefulWidget {
  const _NumberField({
    super.key,
    required this.label,
    required this.value,
    required this.low,
    required this.high,
    required this.onChanged,
    this.unit,
    this.helper,
    this.decimals = false,
  });
  final String label;
  final String? unit;
  final String? helper;
  final num? value;
  final num low;
  final num high;
  final bool decimals;
  final ValueChanged<double?> onChanged;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final _text = TextEditingController(
    text: switch (widget.value) {
      null => '',
      final v when v == v.roundToDouble() => '${v.round()}',
      final v => tr('$v'.replaceAll('.', ','), '$v'),
    },
  );
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _check(String text) {
    final value = parseNumber(text);
    final valid =
        text.trim().isEmpty ||
        (value != null && value >= widget.low && value <= widget.high);
    if (valid) widget.onChanged(value);
    setState(
      () => _problem = valid
          ? null
          : tr(
              'Bitte einen Wert von ${widget.low} bis ${widget.high} eingeben',
              'Please enter a value from ${widget.low} to ${widget.high}',
            ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextField(
      controller: _text,
      keyboardType: TextInputType.numberWithOptions(decimal: widget.decimals),
      inputFormatters: [widget.decimals ? _decimal : _digits],
      onChanged: _check,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixText: widget.unit,
        helperText: widget.helper,
        helperMaxLines: 2,
        errorText: _problem,
        border: const OutlineInputBorder(),
      ),
    ),
  );
}

class _Weight extends StatefulWidget {
  const _Weight(this.settings);
  final UserSettings settings;

  @override
  State<_Weight> createState() => _WeightState();
}

class _WeightState extends State<_Weight> {
  final _text = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _add() {
    final value = parseNumber(_text.text);
    if (value == null || value < 25 || value > 300) {
      setState(
        () => _problem = tr(
          'Bitte einen Wert von 25 bis 300 eingeben',
          'Please enter a value from 25 to 300',
        ),
      );
      return;
    }
    widget.settings.addWeights([BodyWeight(DateTime.now(), value)]);
    FocusScope.of(context).unfocus();
    _text.clear();
    setState(() => _problem = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = widget.settings.weights;
    final weight = widget.settings.weight;
    final height = widget.settings.height;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Title(tr('Gewicht', 'Weight')),
        if (weight != null)
          Text(
            '${formatNumber(weight)} kg',
            style: theme.textTheme.headlineMedium,
          ),
        if (weight != null && height != null)
          Text('BMI ${formatNumber(bodyMassIndex(weight, height.toDouble()))}'),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _text,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [_decimal],
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(
                  labelText: tr('Gewicht heute', 'Weight today'),
                  suffixText: 'kg',
                  errorText: _problem,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: _add,
              child: Text(tr('Eintragen', 'Add')),
            ),
          ],
        ),
        if (entries.length > 1) ...[
          const SizedBox(height: 16),
          LineChart(
            label: tr('Gewicht', 'Weight'),
            color: ChartColors.weight(context),
            isLive: true,
            maxGap: double.infinity,
            points: [
              for (final w in entries)
                ChartPoint(w.time.millisecondsSinceEpoch / 1000, w.kilograms),
            ],
            formatX: (x) => formatDay(
              DateTime.fromMillisecondsSinceEpoch((x * 1000).round()),
            ),
            formatY: (y) => '${formatNumber((y * 10).round() / 10)} kg',
          ),
        ],
        for (final w in entries.reversed.take(5))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${formatNumber(w.kilograms)} kg'),
            subtitle: Text(formatDate(w.time)),
            trailing: IconButton(
              tooltip: tr('Eintrag löschen', 'Delete entry'),
              onPressed: () => widget.settings.removeWeight(w),
              icon: const Icon(Icons.close, size: 20),
            ),
          ),
      ],
    );
  }
}
