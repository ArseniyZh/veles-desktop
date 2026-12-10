import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_level_scale.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';

class AudioLevel extends StatelessWidget {
  const AudioLevel({
    required this.label,
    required this.value,
    required this.icon,
    super.key,
  });
  static const int _segments = 16;
  final String label;
  final double value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ColorScheme colors = Theme.of(context).colorScheme;
    final double level = AudioLevelScale.normalize(value);
    return Semantics(
      label: label,
      value: '${(level * 100).round()}%',
      child: ExcludeSemantics(
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: metrics.itemGap,
          runSpacing: metrics.itemGap / 2,
          children: [
            Icon(icon, size: metrics.iconSize, color: colors.onSurfaceVariant),
            Text(label, style: Theme.of(context).textTheme.labelMedium),
            SizedBox(
              width: metrics.audioLevelWidth,
              height: metrics.audioLevelHeight * 2,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: level, end: level),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : metrics.motion,
                curve: Curves.easeOutCubic,
                builder:
                    (
                      BuildContext context,
                      double displayed,
                      Widget? child,
                    ) => Row(
                      children: [
                        for (int index = 0; index < _segments; index++)
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: metrics.waveformBarGap / 2,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    metrics.radius,
                                  ),
                                  color: Color.lerp(
                                    colors.surfaceContainerHigh,
                                    index == (displayed * _segments).ceil() - 1
                                        ? colors.onSurface
                                        : VelesStatusColors.of(context).success,
                                    (displayed * _segments - index).clamp(0, 1),
                                  ),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                      ],
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
