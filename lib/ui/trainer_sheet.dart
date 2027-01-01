import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../controllers/indoor_ride.dart';
import '../controllers/user_settings.dart';
import '../language.dart';
import '../services.dart';
import '../services/bluetooth.dart';
import '../services/trainer.dart';
import 'format.dart';
import 'settings_screen.dart';

/// How the user wants to ride indoors.
enum TrainerChoice { connected, trial }

/// Looks for the smart trainer and connects it. Null when the user has changed
/// their mind.
Future<TrainerChoice?> showTrainerSheet(BuildContext context) async {
  final trainer = Services.of(context).indoor.trainer;
  final choice = await showModalBottomSheet<TrainerChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TrainerSheet(trainer),
  );
  // Closed while it was connecting.
  if (choice != TrainerChoice.connected) unawaited(trainer.release());
  return choice;
}

class _TrainerSheet extends StatefulWidget {
  const _TrainerSheet(this.trainer);
  final Trainer trainer;

  @override
  State<_TrainerSheet> createState() => _TrainerSheetState();
}

class _TrainerSheetState extends State<_TrainerSheet> {
  StreamSubscription<List<FoundSensor>>? _search;
  List<FoundSensor> _found = const [];
  String? _problem;
  bool _searching = false;

  /// The one that is being connected.
  FoundSensor? _chosen;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _search?.cancel();
    setState(() {
      _problem = null;
      _found = const [];
      _searching = true;
    });
    _search = widget.trainer.search().listen(
      (found) => setState(() => _found = found),
      onError: (Object e) => setState(() {
        _searching = false;
        _problem = e is SensorException
            ? e.message
            : tr(
                'Die Bluetooth-Suche ist fehlgeschlagen.',
                'The Bluetooth search failed.',
              );
      }),
      onDone: () {
        _search = null;
        if (mounted) setState(() => _searching = false);
      },
    );
  }

  Future<void> _connect(FoundSensor trainer) async {
    setState(() {
      _chosen = trainer;
      _problem = null;
    });
    await _search?.cancel();
    _search = null;
    try {
      await widget.trainer.connect(trainer);
      if (mounted) Navigator.pop(context, TrainerChoice.connected);
    } on SensorException catch (e) {
      if (!mounted) return;
      setState(() {
        _chosen = null;
        _searching = false;
        _problem = e.message;
      });
    }
  }

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = Services.of(context).settings;
    Widget busy(String text) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(strokeWidth: 3),
      ),
      title: Text(text),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Rollentrainer verbinden', 'Connect smart trainer'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'Tritt kurz an, damit die Rolle aufwacht. Sie nimmt nur eine '
                    'Verbindung an, also schließe andere Apps wie Zwift.',
                'Pedal a little to wake the trainer up. It takes only one '
                    'connection, so close other apps such as Zwift.',
              ),
            ),
            const SizedBox(height: 8),
            if (_chosen case final chosen?)
              busy(
                tr(
                  'Verbinde mit ${chosen.name} …',
                  'Connecting to ${chosen.name} …',
                ),
              )
            else ...[
              for (final trainer in _found)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.pedal_bike),
                  title: Text(trainer.name),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _connect(trainer),
                ),
              if (_problem case final problem?)
                Text(problem, style: TextStyle(color: theme.colorScheme.error)),
              if (_searching)
                busy(tr('Suche läuft …', 'Searching …'))
              else
                TextButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('Noch einmal suchen', 'Search again')),
                ),
            ],
            const Divider(),
            // The weight decides on the speed uphill, the power on the zones.
            ListenableBuilder(
              listenable: settings,
              builder: (context, _) {
                final weight = settings.weight ?? IndoorRide.usualWeight;
                final power =
                    settings.thresholdPower ?? UserSettings.usualThreshold;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${formatNumber(weight)} kg  ·  $power W'),
                  subtitle: Text(
                    tr(
                      'Dein Gewicht und deine Schwellenleistung',
                      'Your weight and your threshold power',
                    ),
                  ),
                  trailing: TextButton(
                    onPressed: () => openSettings(context),
                    child: Text(tr('Ändern', 'Change')),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => Navigator.pop(context, TrainerChoice.trial),
              child: Text(tr('Ohne Rolle ausprobieren', 'Try without trainer')),
            ),
          ],
        ),
      ),
    );
  }
}
