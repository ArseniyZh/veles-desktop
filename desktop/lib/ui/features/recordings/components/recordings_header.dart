import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/core/components/veles_status_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class RecordingsHeader extends StatelessWidget {
  const RecordingsHeader({
    required this.snapshot,
    required this.ready,
    super.key,
  });
  final RecordingSnapshot snapshot;
  final bool ready;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    final String? status = switch (snapshot.phase) {
      CapturePhase.recording => 'Идёт запись',
      CapturePhase.preparing => 'Подготовка записи…',
      CapturePhase.finalizing => 'Сохранение записи…',
      CapturePhase.failed => 'Ошибка записи',
      CapturePhase.idle => ready ? null : 'Подготовка…',
    };
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: metrics.sectionGap,
      runSpacing: metrics.itemGap,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/icons/veles.png',
              width: metrics.brandIconSize,
              height: metrics.brandIconSize,
              excludeFromSemantics: true,
            ),
            SizedBox(width: metrics.itemGap),
            Flexible(
              child: Text('Veles', style: theme.textTheme.headlineSmall),
            ),
          ],
        ),
        if (status case final String label)
          VelesStatusIndicator(
            label: label,
            tone:
                snapshot.phase == CapturePhase.recording ||
                    snapshot.phase == CapturePhase.failed
                ? VelesStatusTone.error
                : VelesStatusTone.neutral,
            isBusy:
                snapshot.phase == CapturePhase.preparing ||
                snapshot.phase == CapturePhase.finalizing,
          ),
      ],
    );
  }
}
