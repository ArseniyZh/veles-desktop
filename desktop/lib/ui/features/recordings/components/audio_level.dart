import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_level_scale.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';

class AudioLevel extends StatelessWidget {
  const AudioLevel({
    required this.label,
    required this.value,
    required this.icon,
    this.sourceEnabled,
    this.onToggle,
    super.key,
  });
  static const int _segments = 16;
  final String label;
  final double value;
  final IconData icon;
  final bool? sourceEnabled;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ColorScheme colors = Theme.of(context).colorScheme;
    final double level = sourceEnabled == false
        ? 0
        : AudioLevelScale.normalize(value);
    return Semantics(
      label: label,
      value: sourceEnabled == false ? 'Выключен' : '${(level * 100).round()}%',
      toggled: sourceEnabled,
      button: sourceEnabled == null ? null : true,
      enabled: sourceEnabled == null ? null : onToggle != null,
      onTap: onToggle,
      child: ExcludeSemantics(
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: metrics.itemGap,
          runSpacing: metrics.itemGap / 2,
          children: [
            if (sourceEnabled == null) ...[
              Icon(
                icon,
                size: metrics.iconSize,
                color: colors.onSurfaceVariant,
              ),
              Text(label, style: Theme.of(context).textTheme.labelMedium),
            ] else
              OutlinedButtonTheme(
                data: OutlinedButtonThemeData(
                  style: OutlinedButtonTheme.of(context).style?.copyWith(
                    side: WidgetStatePropertyAll(
                      BorderSide(color: colors.outlineVariant),
                    ),
                    textStyle: WidgetStatePropertyAll(
                      Theme.of(context).textTheme.labelMedium,
                    ),
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (Set<WidgetState> states) =>
                          sourceEnabled == false ||
                              states.contains(WidgetState.disabled)
                          ? colors.onSurfaceVariant
                          : colors.onSurface,
                    ),
                  ),
                ),
                child: VelesButton(
                  icon: icon,
                  label: label,
                  onPressed: onToggle,
                  variant: VelesButtonVariant.secondary,
                ),
              ),
            SizedBox(
              width: metrics.audioLevelWidth,
              height: metrics.audioLevelHeight * 2,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: level, end: level),
                duration:
                    sourceEnabled == false ||
                        MediaQuery.disableAnimationsOf(context)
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
