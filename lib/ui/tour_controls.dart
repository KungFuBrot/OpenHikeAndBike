import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../controllers/live_controller.dart';
import '../language.dart';
import '../logic/analysis.dart';
import '../services.dart';
import '../services/heart_rate_sensor.dart';
import 'cockpit.dart';
import 'format.dart';
import 'heart_colors.dart';
import 'motion.dart';
import 'ride_screen.dart';
import 'sensor_sheet.dart';
import 'tour_screen.dart';

// What the focus screen and the one for the smart trainer share.

/// Milliseconds. Numbers that change every second have to stand still to be
/// read.
const quickNumber = 250;

const wideButton = Size.fromHeight(56);
final wideButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(20),
);

/// The heart rate for the way, null when it is not live.
int? liveHeartRate(LiveController live) {
  final heart = live.heartRate;
  if (heart == null || live.sensorState.isIdle) return null;
  final age = DateTime.now().difference(heart.time);
  return age <= LiveController.live ? heart.value.round() : null;
}

/// The live heart rate with its zones. The screen around it builds it again
/// with every value, and every second to see when the last one is too old.
class PulseRing extends StatelessWidget {
  const PulseRing(this.services, {super.key});
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final live = services.live;
    final scheme = Theme.of(context).colorScheme;
    final maximum = services.settings.maxHeartRate;
    final heart = liveHeartRate(live);
    final color = heart == null
        ? scheme.outline
        : heartColor(heart.toDouble(), maximum);
    // Nobody rides with less than this part of the maximum.
    const least = 0.4;
    double part(double ofMaximum) => (ofMaximum - least) / (1 - least);
    return RingGauge(
      part: heart == null ? null : part(heart / (maximum ?? usualMaximum)),
      color: color,
      steps: [
        for (final zone in HeartZone.values)
          (part(0.5 + 0.1 * zone.index), zoneColor(zone)),
      ],
      value: heart == null
          ? const Text('–')
          : CountUp(
              heart.toDouble(),
              format: (v) => '${v.round()}',
              milliseconds: quickNumber,
            ),
      unit: 'bpm',
      symbol: BeatingHeart(beatsPerMinute: heart, color: color, size: 22),
      note: heart != null
          ? (maximum == null
                ? tr('Puls', 'Heart rate')
                : HeartZone.of(heart, maximum).title)
          : live.sensorName == null
          ? tr('Sensor verbinden', 'Connect sensor')
          : switch (live.sensorState) {
              SensorState.connected => tr('Puls', 'Heart rate'),
              SensorState.notWorn => tr('Nicht getragen', 'Not being worn'),
              SensorState.noPulse => tr('Kein Puls messbar', 'No pulse found'),
              _ => tr('Sensor wird gesucht', 'Looking for the sensor'),
            },
      onTap: () => showSensorSheet(context),
    );
  }
}

/// A big number below its name.
class LabelledNumber extends StatelessWidget {
  const LabelledNumber(this.label, this.value, {super.key, this.sign});
  final String label;
  final String value;
  final Widget? sign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 6,
          children: [
            ?sign,
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: theme.textTheme.headlineMedium?.copyWith(
              height: 1.15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// Time and distance of the running tour, between the rings.
class TourNumbers extends StatelessWidget {
  const TourNumbers({
    super.key,
    required this.time,
    required this.distance,
    required this.isPaused,
  });
  final Duration time;
  final double distance;
  final bool isPaused;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      spacing: 10,
      children: [
        LabelledNumber(
          tr('Zeit', 'Time'),
          formatDuration(time),
          sign: RecordingDot(isOn: time.inSeconds.isEven, isPaused: isPaused),
        ),
        LabelledNumber(tr('Strecke', 'Distance'), formatDistance(distance)),
      ],
    ),
  );
}

/// Pause and end of the running tour.
class TourButtons extends StatelessWidget {
  const TourButtons({super.key, required this.onEnd});
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final recorder = Services.of(context).recorder;
    final scheme = Theme.of(context).colorScheme;
    final paused = recorder.paused;
    return Row(
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: motion(context, 250),
            child: paused
                ? FilledButton.icon(
                    key: const ValueKey('resume'),
                    style: FilledButton.styleFrom(
                      minimumSize: wideButton,
                      shape: wideButtonShape,
                    ),
                    onPressed: recorder.resume,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(tr('Weiter', 'Resume')),
                  )
                : FilledButton.tonalIcon(
                    key: const ValueKey('pause'),
                    style: FilledButton.styleFrom(
                      minimumSize: wideButton,
                      shape: wideButtonShape,
                    ),
                    onPressed: recorder.busy ? null : recorder.pause,
                    icon: const Icon(Icons.pause),
                    label: const Text('Pause'),
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: wideButton,
              shape: wideButtonShape,
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: recorder.busy ? null : onEnd,
            icon: const Icon(Icons.stop),
            label: Text(tr('Beenden', 'End')),
          ),
        ),
      ],
    );
  }
}

/// Whether the user is sure.
Future<bool> ask(
  BuildContext context,
  String title,
  String text,
  String yes,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

enum _Choice { save, discard }

/// For a screen that ends the running tour.
mixin EndsTour<T extends StatefulWidget> on State<T> {
  /// The tour is being saved, and its page opens next.
  bool isEnding = false;

  /// Ends the tour, and then what belongs to it with [after]. Shows how it
  /// went. [note] is a sentence for the question before.
  Future<void> endTour({
    String? note,
    required Future<void> Function() after,
  }) async {
    final recorder = Services.of(context).recorder;
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Aufzeichnung beenden?', 'End recording?')),
        content: Text(
          [
            tr(
              'Danach siehst du die Auswertung. Du findest sie später unter '
                  '„Touren“.',
              'Next you will see the summary. You can find it later under '
                  '“Tours”.',
            ),
            ?note,
          ].join(' '),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _Choice.discard),
            child: Text(tr('Verwerfen', 'Discard')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Weiter aufzeichnen', 'Keep recording')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _Choice.save),
            child: Text(tr('Speichern', 'Save')),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _Choice.discard &&
        !await ask(
          context,
          tr('Tour wirklich verwerfen?', 'Really discard the tour?'),
          tr(
            'Die Aufzeichnung wird endgültig gelöscht.',
            'The recording will be deleted for good.',
          ),
          tr('Verwerfen', 'Discard'),
        )) {
      return;
    }
    if (!mounted) return;
    final navigator = Navigator.of(context);
    setState(() => isEnding = true);
    try {
      final tour = choice == _Choice.save ? await recorder.stop() : null;
      if (choice == _Choice.discard) await recorder.discard();
      await after();
      if (!mounted) return;
      if (tour == null) return navigator.pop();
      unawaited(
        navigator.pushReplacement(
          MaterialPageRoute<void>(builder: (_) => TourScreen(tour.id)),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => isEnding = false);
      showProblem(
        context,
        tr(
          'Das hat nicht geklappt. Die Daten sind noch da, versuche es noch '
              'einmal.',
          'That did not work. The data is still there, please try again.',
        ),
      );
    }
  }
}

class SavingPage extends StatelessWidget {
  const SavingPage({super.key});

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(tr('Wird gespeichert …', 'Saving …')),
          ],
        ),
      ),
    ),
  );
}
