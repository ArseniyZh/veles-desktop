import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';

enum VelesStatusTone { neutral, info, success, warning, error }

class VelesStatusIndicator extends StatelessWidget {
  const VelesStatusIndicator({
    super.key,
    required this.label,
    this.tone = VelesStatusTone.neutral,
    this.isBusy = false,
  });

  final String label;
  final VelesStatusTone tone;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    final VelesStatusColors statuses = VelesStatusColors.of(context);
    final Color color = switch (tone) {
      VelesStatusTone.neutral => theme.colorScheme.onSurfaceVariant,
      VelesStatusTone.info => statuses.info,
      VelesStatusTone.success => statuses.success,
      VelesStatusTone.warning => statuses.warning,
      VelesStatusTone.error => theme.colorScheme.error,
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isBusy)
            VelesActivityIndicator(color: color)
          else
            ExcludeSemantics(
              child: Icon(
                Icons.circle,
                size: metrics.statusDotSize,
                color: color,
              ),
            ),
          SizedBox(width: metrics.itemGap),
          Flexible(child: Text(label, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
