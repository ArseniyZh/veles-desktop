import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/catalog/components/catalog_section.dart';
import 'package:veles_desktop/ui/core/components/veles_status_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogStatusSection extends StatelessWidget {
  const CatalogStatusSection({super.key});

  @override
  Widget build(BuildContext context) => CatalogSection(
    title: 'Состояния',
    description: 'Текст, цвет и индикатор выполнения.',
    child: Wrap(
      spacing: VelesMetrics.of(context).itemGap,
      runSpacing: VelesMetrics.of(context).itemGap,
      children: const [
        VelesStatusIndicator(label: 'Ожидание'),
        VelesStatusIndicator(label: 'Информация', tone: VelesStatusTone.info),
        VelesStatusIndicator(label: 'Готово', tone: VelesStatusTone.success),
        VelesStatusIndicator(
          label: 'Требуется внимание',
          tone: VelesStatusTone.warning,
        ),
        VelesStatusIndicator(label: 'Ошибка', tone: VelesStatusTone.error),
        VelesStatusIndicator(label: 'Выполняется', isBusy: true),
      ],
    ),
  );
}
