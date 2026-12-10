import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/catalog/components/catalog_section.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogPanelSection extends StatelessWidget {
  const CatalogPanelSection({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    return CatalogSection(
      title: 'Типографика',
      description: 'Текстовые роли из общей темы.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Пространство для будущих сценариев',
            style: theme.textTheme.titleLarge,
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            'Длинный русский текст переносится по ширине панели. Размер шрифта может увеличиваться системными настройками, а контейнер растёт вместе с содержимым.',
            style: theme.textTheme.bodyLarge,
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            'Текст интерфейса: названия, действия и списки.',
            style: theme.textTheme.bodyMedium,
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            'Подписи и пояснения используют общую типографику.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
