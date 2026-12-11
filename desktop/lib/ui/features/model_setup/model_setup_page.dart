import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/model_preparation.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/model_setup/model_setup_controller.dart';
import 'package:veles_desktop/ui/features/model_setup/model_download_list.dart';

class ModelSetupPage extends StatelessWidget {
  const ModelSetupPage({
    required this.controller,
    required this.child,
    super.key,
  });
  final ModelSetupController controller;
  final Widget child;
  static String _megabytes(int bytes) => (bytes / 1000000).ceil().toString();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, Widget? child) {
      if (controller.complete) return this.child;
      final VelesMetrics metrics = VelesMetrics.of(context);
      final ThemeData theme = Theme.of(context);
      final ModelPreparation? state = controller.snapshot;
      final bool downloading =
          controller.busy && state?.phase == ModelPreparationPhase.downloading;
      final String title = controller.error != null
          ? 'Не удалось подготовить модели'
          : !controller.busy && state?.phase == ModelPreparationPhase.required
          ? 'Добро пожаловать в Veles'
          : downloading
          ? 'Скачиваем модели…'
          : controller.action == ModelSetupAction.prepare
          ? 'Проверяем файлы…'
          : 'Проверяем модели…';
      return SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(metrics.pagePadding),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: metrics.recordingPanelBreakpoint,
              ),
              child: VelesPanel(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Image.asset(
                          'assets/icons/veles.png',
                          width: metrics.brandIconSize,
                          height: metrics.brandIconSize,
                          excludeFromSemantics: true,
                        ),
                        SizedBox(width: metrics.itemGap),
                        Expanded(
                          child: Text(title, style: theme.textTheme.titleLarge),
                        ),
                      ],
                    ),
                    SizedBox(height: metrics.sectionGap),
                    if (controller.error case final String error) ...[
                      Text(
                        error,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                      SizedBox(height: metrics.sectionGap),
                      VelesButton(
                        label: 'Повторить',
                        onPressed: controller.busy ? null : controller.retry,
                      ),
                    ] else if (!controller.busy && state != null) ...[
                      Text(
                        'Скачайте модели для расшифровки.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      SizedBox(height: metrics.sectionGap),
                      ModelDownloadList(
                        models: state.models,
                        onOpenSource: controller.openSource,
                      ),
                      SizedBox(height: metrics.sectionGap),
                      Text(
                        'Расшифровка работает офлайн. Аудиозаписи не отправляются на серверы.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (controller.sourceError case final String error) ...[
                        SizedBox(height: metrics.itemGap),
                        Text(
                          error,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      SizedBox(height: metrics.sectionGap),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: metrics.sectionGap,
                          runSpacing: metrics.itemGap,
                          children: [
                            Text(
                              'Всего: ${_megabytes(state.totalBytes)} МБ',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            VelesButton(
                              label: 'Скачать модели',
                              onPressed: controller.download,
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      LinearProgressIndicator(
                        value: downloading ? state?.fraction : null,
                        semanticsLabel: title,
                      ),
                      SizedBox(height: metrics.itemGap),
                      if (downloading && state != null)
                        Text(
                          '${(state.fraction * 100).floor()}% · ${_megabytes(state.completedBytes)} / ${_megabytes(state.totalBytes)} МБ',
                          style: theme.textTheme.bodyMedium,
                        )
                      else
                        Text(
                          'Это может занять некоторое время.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
