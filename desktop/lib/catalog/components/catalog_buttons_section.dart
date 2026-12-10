import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/catalog/components/catalog_section.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogButtonsSection extends StatefulWidget {
  const CatalogButtonsSection({super.key});

  @override
  State<CatalogButtonsSection> createState() => _CatalogButtonsSectionState();
}

class _CatalogButtonsSectionState extends State<CatalogButtonsSection> {
  int _pressCount = 0;
  bool _isLoading = false;

  void _countPress() => setState(() => _pressCount += 1);

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    return CatalogSection(
      title: 'Кнопки',
      description: 'Обычные, недоступные и выполняющиеся действия.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: metrics.itemGap,
            runSpacing: metrics.itemGap,
            children: [
              VelesButton(label: 'Основное действие', onPressed: _countPress),
              VelesButton(
                label: 'Дополнительное',
                variant: VelesButtonVariant.secondary,
                onPressed: _countPress,
              ),
              VelesButton(
                label: 'Без заливки',
                variant: VelesButtonVariant.ghost,
                onPressed: _countPress,
              ),
              const VelesButton(label: 'Недоступно', onPressed: null),
              VelesIconButton(
                icon: Icons.mic_none,
                label: 'Проверить кнопку с иконкой',
                onPressed: _countPress,
              ),
              const VelesIconButton(
                icon: Icons.mic_off_outlined,
                label: 'Микрофон недоступен',
                onPressed: null,
              ),
            ],
          ),
          SizedBox(height: metrics.itemGap),
          Text('Нажатий: $_pressCount'),
          SizedBox(height: metrics.itemGap),
          Wrap(
            spacing: metrics.itemGap,
            runSpacing: metrics.itemGap,
            children: [
              VelesButton(
                label: 'Пробное выполнение',
                isLoading: _isLoading,
                onPressed: () => setState(() => _isLoading = true),
              ),
              VelesIconButton(
                icon: Icons.sync,
                label: 'Пробное выполнение с иконкой',
                isLoading: _isLoading,
                onPressed: () => setState(() => _isLoading = true),
              ),
              VelesButton(
                label: 'Завершить пример',
                variant: VelesButtonVariant.secondary,
                onPressed: _isLoading
                    ? () => setState(() => _isLoading = false)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
