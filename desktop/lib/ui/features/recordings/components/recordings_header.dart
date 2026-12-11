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
    final String? status = switch (snapshot.phase) {
      CapturePhase.recording => 'Идёт запись',
      CapturePhase.preparing => 'Подготовка записи…',
      CapturePhase.finalizing => 'Сохранение записи…',
      CapturePhase.failed => 'Ошибка записи',
      CapturePhase.idle => ready ? null : 'Подготовка…',
    };
    if (status == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: metrics.sectionGap),
      child: Align(
        alignment: Alignment.centerRight,
        child: VelesStatusIndicator(
          label: status,
          tone:
              snapshot.phase == CapturePhase.recording ||
                  snapshot.phase == CapturePhase.failed
              ? VelesStatusTone.error
              : VelesStatusTone.neutral,
          isBusy:
              snapshot.phase == CapturePhase.preparing ||
              snapshot.phase == CapturePhase.finalizing,
        ),
      ),
    );
  }
}
