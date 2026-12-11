import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class TranscriptActionButton extends StatelessWidget {
  const TranscriptActionButton({
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.trailingIcon,
    super.key,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final IconData? trailingIcon;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    final ButtonStyle style = OutlinedButton.styleFrom(
      padding: EdgeInsets.all(metrics.controlPaddingVertical),
      minimumSize: Size.zero,
      textStyle: theme.textTheme.bodySmall,
      side: BorderSide(color: theme.colorScheme.outlineVariant),
    ).merge(OutlinedButtonTheme.of(context).style);
    return OutlinedButtonTheme(
      data: OutlinedButtonThemeData(style: style),
      child: VelesButton(
        label: label,
        onPressed: onPressed,
        isLoading: isLoading,
        trailingIcon: trailingIcon,
        variant: VelesButtonVariant.secondary,
      ),
    );
  }
}
