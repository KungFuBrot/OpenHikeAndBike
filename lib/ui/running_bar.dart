import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../services.dart';
import 'cockpit.dart';
import 'focus_screen.dart';
import 'format.dart';
import 'visible_builder.dart';

/// Leads back to the focus screen from every page, while a tour is recorded or
/// a route is followed.
class RunningBar extends StatefulWidget {
  const RunningBar({super.key});

  @override
  State<RunningBar> createState() => _RunningBarState();
}

class _RunningBarState extends State<RunningBar> {
  late final _recorder = Services.of(context).recorder;

  /// Keeps the time going while no positions arrive.
  final _clock = ValueNotifier(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_recorder.active) _clock.value++;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recorder = _recorder;
    final navigation = Services.of(context).navigation;
    return VisibleBuilder(
      listenable: Listenable.merge([recorder, navigation, _clock]),
      builder: (context) {
        if (!recorder.active && !navigation.active) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final (:colors, :ink) = accentOf(theme.colorScheme);
        final left = navigation.progress?.remaining;
        final (icon, title, text) = recorder.active
            ? (
                recorder.paused ? Icons.pause : Icons.fiber_manual_record,
                recorder.paused
                    ? 'Pause'
                    : recorder.indoor
                    ? tr('Indoor-Fahrt läuft', 'Indoor ride')
                    : tr('Aufzeichnung läuft', 'Recording'),
                '${formatDuration(recorder.elapsed)}  ·  '
                    '${formatDistance(recorder.stats.distance)}',
              )
            : (
                Icons.navigation,
                tr('Navigation läuft', 'Navigating'),
                left == null
                    ? ''
                    : tr(
                        'Noch ${formatDistance(left)}',
                        '${formatDistance(left)} left',
                      ),
              );
        return Container(
          margin: const EdgeInsets.fromLTRB(8, 4, 8, 6),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: colors),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => openFocus(context),
              child: SizedBox(
                height: 56,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(icon, color: ink),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(text, style: TextStyle(color: ink)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.open_in_full, size: 18, color: ink),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
