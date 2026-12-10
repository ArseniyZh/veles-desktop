import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';

class VelesIconButton extends StatelessWidget {
  const VelesIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    value: isLoading ? 'Выполняется' : null,
    child: IconButton(
      onPressed: isLoading ? null : onPressed,
      icon: isLoading
          ? VelesActivityIndicator(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            )
          : Icon(icon),
    ),
  );
}
