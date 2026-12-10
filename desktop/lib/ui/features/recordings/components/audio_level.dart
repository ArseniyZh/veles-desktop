import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class AudioLevel extends StatelessWidget {
  const AudioLevel({required this.label, required this.value, super.key});
  final String label;
  final double value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      SizedBox(height: VelesMetrics.of(context).itemGap),
      Semantics(
        label: label,
        value: '${(value * 100).round()}%',
        child: LinearProgressIndicator(
          value: value,
          minHeight: VelesMetrics.of(context).audioLevelHeight,
        ),
      ),
    ],
  );
}
