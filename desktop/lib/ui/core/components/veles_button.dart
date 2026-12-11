import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

enum VelesButtonVariant { primary, secondary, ghost }

class VelesButton extends StatelessWidget {
  const VelesButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = VelesButtonVariant.primary,
    this.isLoading = false,
    this.icon,
    this.trailingIcon,
  });

  final String label;
  final VoidCallback? onPressed;
  final VelesButtonVariant variant;
  final bool isLoading;
  final IconData? icon;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isLoading) ...[
          VelesActivityIndicator(color: colors.onSurfaceVariant),
          SizedBox(width: VelesMetrics.of(context).itemGap),
        ] else if (icon case final IconData symbol) ...[
          Icon(symbol, size: VelesMetrics.of(context).iconSize),
          SizedBox(width: VelesMetrics.of(context).itemGap),
        ],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
        if (trailingIcon case final IconData symbol) ...[
          SizedBox(width: VelesMetrics.of(context).itemGap),
          Icon(symbol, size: VelesMetrics.of(context).iconSize),
        ],
      ],
    );
    final VoidCallback? action = isLoading ? null : onPressed;
    return Semantics(
      value: isLoading ? 'Выполняется' : null,
      child: switch (variant) {
        VelesButtonVariant.primary => FilledButton(
          onPressed: action,
          child: content,
        ),
        VelesButtonVariant.secondary => OutlinedButton(
          onPressed: action,
          child: content,
        ),
        VelesButtonVariant.ghost => TextButton(
          onPressed: action,
          child: content,
        ),
      },
    );
  }
}
