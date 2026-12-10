import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogHeader extends StatelessWidget {
  const CatalogHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    return Row(
      children: [
        Image.asset(
          'assets/icons/veles.png',
          width: metrics.controlHeight,
          height: metrics.controlHeight,
          semanticLabel: 'Veles',
        ),
        SizedBox(width: metrics.itemGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Дизайн-код Veles', style: theme.textTheme.headlineMedium),
              Text(
                'Компактная UI-база · macOS',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
