import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/catalog/components/catalog_section.dart';
import 'package:veles_desktop/ui/core/components/veles_text_field.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class CatalogFieldsSection extends StatefulWidget {
  const CatalogFieldsSection({super.key});

  @override
  State<CatalogFieldsSection> createState() => _CatalogFieldsSectionState();
}

class _CatalogFieldsSectionState extends State<CatalogFieldsSection> {
  String _text = '';

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    return CatalogSection(
      title: 'Ввод текста',
      description:
          'Постоянная подпись, пояснение и отдельное сообщение об ошибке.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VelesTextField(
            label: 'Текст для проверки',
            hint: 'Введите текст на русском',
            helperText: 'Это локальный пример: текст никуда не отправляется.',
            onChanged: (String value) => setState(() => _text = value),
          ),
          SizedBox(height: metrics.itemGap),
          Text(_text.isEmpty ? 'Поле пока пустое' : 'Введено: $_text'),
          SizedBox(height: metrics.sectionGap),
          const VelesTextField(
            label: 'Пример ошибки',
            hint: 'Значение не задано',
            errorText: 'Не удалось сохранить значение. Проверьте ввод и повторите действие.',
          ),
          SizedBox(height: metrics.sectionGap),
          const VelesTextField(
            label: 'Недоступное поле',
            enabled: false,
            helperText: 'Поле недоступно в текущем состоянии.',
          ),
        ],
      ),
    );
  }
}
