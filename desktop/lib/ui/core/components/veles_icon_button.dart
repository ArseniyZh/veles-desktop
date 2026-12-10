import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

enum VelesIconButtonVariant { standard, plain, primary }

class VelesIconButton extends StatelessWidget {
  const VelesIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.variant = VelesIconButtonVariant.standard,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final VelesIconButtonVariant variant;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    value: isLoading ? 'Выполняется' : null,
    child: IconButton(
      style: switch (variant) {
        VelesIconButtonVariant.standard => null,
        VelesIconButtonVariant.plain => IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
        ),
        VelesIconButtonVariant.primary => IconButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Theme.of(context).colorScheme.onPrimary,
          minimumSize: Size.square(VelesMetrics.of(context).playbackButtonSize),
          shape: const CircleBorder(),
        ),
      },
      onPressed: isLoading ? null : onPressed,
      icon: isLoading
          ? VelesActivityIndicator(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            )
          : Icon(icon),
    ),
  );
}
