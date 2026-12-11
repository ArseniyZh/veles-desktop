import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_source.dart';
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
    this.onSourceChanged,
    super.key,
  });
  final RecordingSnapshot snapshot;
  final VoidCallback? onToggle;
  final void Function(AudioSource source, bool enabled)? onSourceChanged;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    final bool recording = snapshot.phase == CapturePhase.recording;
    final bool pending =
        snapshot.phase == CapturePhase.preparing ||
        snapshot.phase == CapturePhase.finalizing;
    final Widget details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          recording
              ? 'Идёт запись · ${audioTime(snapshot.elapsedMs)}'
              : 'Новая запись',
          style: theme.textTheme.titleLarge?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (snapshot.message case final String message) ...[
          SizedBox(height: metrics.itemGap / 2),
          Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        SizedBox(height: metrics.sectionGap),
        Wrap(
          spacing: metrics.sectionGap,
          runSpacing: metrics.itemGap,
          children: [
            AudioLevel(
              label: 'Звук Mac',
              value: snapshot.systemLevel,
              icon: snapshot.systemEnabled
                  ? Icons.volume_up_outlined
                  : Icons.volume_off_outlined,
              sourceEnabled: snapshot.systemEnabled,
              onToggle: pending || onSourceChanged == null
                  ? null
                  : () => onSourceChanged!(
                      AudioSource.system,
                      !snapshot.systemEnabled,
                    ),
            ),
            AudioLevel(
              label: 'Микрофон',
              value: snapshot.microphoneLevel,
              icon: snapshot.microphoneEnabled
                  ? Icons.mic_none_rounded
                  : Icons.mic_off_outlined,
              sourceEnabled: snapshot.microphoneEnabled,
              onToggle: pending || onSourceChanged == null
                  ? null
                  : () => onSourceChanged!(
                      AudioSource.microphone,
                      !snapshot.microphoneEnabled,
                    ),
            ),
          ],
        ),
        if (snapshot.sourcesMuted) ...[
          SizedBox(height: metrics.itemGap),
          Text(
            'Оба источника выключены',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    final Widget action = VelesButton(
      label: pending
          ? 'Подождите…'
          : recording
          ? 'Остановить и сохранить'
          : 'Начать запись',
      icon: recording ? Icons.stop_rounded : Icons.circle,
      onPressed: pending ? null : onToggle,
      isLoading: pending,
    );
    return VelesPanel(
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double scale = MediaQuery.textScalerOf(context).scale(1);
          if (constraints.maxWidth < metrics.recordingPanelBreakpoint * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                details,
                SizedBox(height: metrics.sectionGap),
                action,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              SizedBox(width: metrics.sectionGap),
              action,
            ],
          );
        },
      ),
    );
  }
}
