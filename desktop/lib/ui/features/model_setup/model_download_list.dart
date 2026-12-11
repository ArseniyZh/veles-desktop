import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/model_download.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class ModelDownloadList extends StatelessWidget {
  const ModelDownloadList({
    required this.models,
    required this.onOpenSource,
    super.key,
  });
  final List<ModelDownload> models;
  final void Function(ModelDownload model) onOpenSource;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final ModelDownload model in models) ...[
          if (model != models.first) Divider(height: metrics.sectionGap),
          Builder(
            builder: (BuildContext context) {
              final (String name, String purpose) = switch (model.kind) {
                ModelKind.gigaam => (
                  'GigaAM v3',
                  'Преобразует русскую речь в текст.',
                ),
                ModelKind.segmentation => (
                  'Pyannote segmentation 3.0',
                  'Определяет участки речи и их границы.',
                ),
                ModelKind.speakerEmbedding => (
                  'NVIDIA TitaNet Small',
                  'Различает голоса и объединяет реплики одного спикера.',
                ),
              };
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: metrics.itemGap,
                    runSpacing: metrics.itemGap / 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      TextButtonTheme(
                        data: TextButtonThemeData(
                          style: theme.textButtonTheme.style?.copyWith(
                            minimumSize: const WidgetStatePropertyAll(
                              Size.zero,
                            ),
                            padding: WidgetStatePropertyAll(
                              EdgeInsets.all(metrics.itemGap / 2),
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: WidgetStatePropertyAll(
                              theme.textTheme.bodySmall,
                            ),
                            foregroundColor: WidgetStatePropertyAll(
                              theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        child: VelesButton(
                          label: 'Источник',
                          trailingIcon: Icons.open_in_new,
                          variant: VelesButtonVariant.ghost,
                          onPressed: () => onOpenSource(model),
                        ),
                      ),
                      Text(
                        '≈${(model.bytes / 1000000).round()} МБ',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: metrics.itemGap / 2),
                  Text(purpose, style: theme.textTheme.bodyMedium),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}
