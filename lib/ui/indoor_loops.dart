import 'package:material_ui/material_ui.dart';

import '../language.dart';
import '../logic/indoor_route.dart';
import 'format.dart';
import 'road_view.dart';

/// The loops of VeloRoom to choose from.
class IndoorLoops extends StatelessWidget {
  const IndoorLoops({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final IndoorLoop selected;
  final ValueChanged<IndoorLoop> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      children: [
        for (final loop in IndoorLoop.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              selected: loop == selected,
              button: true,
              child: Card(
                clipBehavior: Clip.antiAlias,
                color: loop == selected ? scheme.primaryContainer : null,
                child: InkWell(
                  onTap: () => onChanged(loop),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                loop.label,
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            if (loop == selected)
                              Icon(Icons.check_circle, color: scheme.primary),
                          ],
                        ),
                        Text(
                          [
                            formatDistance(loop.route.length),
                            loop.character,
                            tr(
                              '${loop.route.ascent.round()} m bergauf',
                              '${loop.route.ascent.round()} m uphill',
                            ),
                          ].join('  ·  '),
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 48,
                          child: GradientProfile(loop.route),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
