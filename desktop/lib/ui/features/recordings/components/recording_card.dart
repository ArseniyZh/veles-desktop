import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';
import 'package:veles_desktop/ui/features/recordings/components/playback_toolbar.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_actions.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcription_button.dart';
import 'package:veles_desktop/ui/features/recordings/components/waveform_seek_bar.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

class RecordingCard extends StatelessWidget {
  const RecordingCard({
    required this.recording,
    required this.playback,
    required this.waveform,
    required this.onSelect,
    this.firstInDay = true,
    this.lastInDay = true,
    this.onRename,
    this.onDelete,
    this.actionsEnabled = true,
    this.transcription,
    super.key,
  });
  final AudioRecording recording;
  final PlaybackController playback;
  final WaveformController waveform;
  final VoidCallback onSelect;
  final bool firstInDay;
  final bool lastInDay;
  final Future<void> Function(String)? onRename;
  final Future<void> Function()? onDelete;
  final bool actionsEnabled;
  final TranscriptionController? transcription;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: playback,
    builder: (BuildContext context, Widget? child) {
      final VelesMetrics metrics = VelesMetrics.of(context);
      final ColorScheme colors = Theme.of(context).colorScheme;
      final bool selected =
          playback.expanded && playback.selected?.id == recording.id;
      final bool available = recording.status != RecordingStatus.failed;
      return ClipRRect(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(firstInDay ? metrics.panelRadius : 0),
          bottom: Radius.circular(lastInDay ? metrics.panelRadius : 0),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? colors.surfaceContainer
                : colors.surfaceContainerLow,
          ),
          child: AnimatedSize(
            alignment: Alignment.topCenter,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : metrics.motion,
            curve: Curves.easeOutCubic,
            child: Padding(
              padding: EdgeInsets.all(metrics.panelPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: onSelect,
                    borderRadius: BorderRadius.circular(metrics.radius),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: metrics.itemGap / 2,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            available
                                ? Icons.graphic_eq
                                : Icons.warning_amber_rounded,
                            size: metrics.iconSize,
                          ),
                          SizedBox(width: metrics.itemGap),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Tooltip(
                                  message: recording.title,
                                  child: Text(
                                    recording.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                  ),
                                ),
                                Text(
                                  RecordingDate.title(recording.createdAt),
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: metrics.itemGap),
                          Text(
                            audioTime(recording.durationMs),
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                          if (onRename != null && onDelete != null) ...[
                            SizedBox(width: metrics.itemGap),
                            RecordingActions(
                              recording: recording,
                              onRename: onRename!,
                              onDelete: onDelete!,
                              enabled: actionsEnabled,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (recording.status == RecordingStatus.interrupted)
                    Text(
                      'Запись была прервана',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  if (selected) ...[
                    SizedBox(height: metrics.itemGap),
                    if (available)
                      ListenableBuilder(
                        listenable: waveform,
                        builder: (BuildContext context, Widget? child) =>
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                WaveformSeekBar(
                                  controller: playback,
                                  waveform: waveform.recordingId == recording.id
                                      ? waveform.data
                                      : null,
                                ),
                                SizedBox(height: metrics.itemGap / 2),
                                PlaybackToolbar(controller: playback),
                                if (transcription
                                    case final TranscriptionController
                                        controller) ...[
                                  SizedBox(height: metrics.itemGap),
                                  TranscriptionButton(
                                    recording: recording,
                                    controller: controller,
                                  ),
                                ],
                                if (waveform.loading)
                                  Text(
                                    'Подготавливаем форму звука…',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                if (waveform.error case final String error)
                                  Text(
                                    error,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                              ],
                            ),
                      ),
                    if (playback.blocked && available)
                      const Text(
                        'Прослушивание приостановлено на время записи.',
                      ),
                    if (recording.warning case final String warning)
                      Text(
                        warning,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (playback.error case final String error)
                      Text(error, style: TextStyle(color: colors.error)),
                  ],
                  if (!lastInDay) ...[
                    SizedBox(height: metrics.itemGap),
                    Divider(height: 1, color: colors.outlineVariant),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
