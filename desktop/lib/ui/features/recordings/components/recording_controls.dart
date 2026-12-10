import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_level.dart';

class RecordingControls extends StatelessWidget {
  const RecordingControls({
    required this.snapshot,
    required this.onToggle,
    super.key,
  });
  final RecordingSnapshot snapshot;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final bool recording = snapshot.phase == CapturePhase.recording;
    final bool pending =
        snapshot.phase == CapturePhase.preparing ||
        snapshot.phase == CapturePhase.finalizing;
    return VelesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            recording
                ? 'Идёт запись · ${audioTime(snapshot.elapsedMs)}'
                : 'Запись звука',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            snapshot.message ??
                'Звук Mac и ваш микрофон записываются одновременно.',
          ),
          SizedBox(height: metrics.sectionGap),
          AudioLevel(label: 'Звук Mac', value: snapshot.systemLevel),
          SizedBox(height: metrics.itemGap),
          AudioLevel(label: 'Микрофон', value: snapshot.microphoneLevel),
          SizedBox(height: metrics.sectionGap),
          Align(
            alignment: Alignment.centerLeft,
            child: VelesButton(
              label: pending
                  ? 'Подождите…'
                  : recording
                  ? 'Остановить и сохранить'
                  : 'Начать запись',
              onPressed: pending ? null : onToggle,
              isLoading: pending,
            ),
          ),
        ],
      ),
    );
  }
}
