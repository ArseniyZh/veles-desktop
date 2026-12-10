import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogSection extends StatelessWidget {
  const CatalogSection({
    super.key,
    required this.title,
    required this.description,
    required this.child,
  });

  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    return VelesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          SizedBox(height: metrics.itemGap),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: metrics.itemGap),
          child,
        ],
      ),
    );
  }
}
