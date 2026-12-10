import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';
import 'package:veles_desktop/ui/features/recordings/components/playback_toolbar.dart';
import 'package:veles_desktop/ui/features/recordings/components/waveform_seek_bar.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';

class RecordingCard extends StatelessWidget {
  const RecordingCard({
    required this.recording,
    required this.playback,
    required this.waveform,
    required this.onSelect,
    super.key,
  });
  final AudioRecording recording;
  final PlaybackController playback;
  final WaveformController waveform;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: playback,
    builder: (BuildContext context, Widget? child) {
      final VelesMetrics metrics = VelesMetrics.of(context);
      final ColorScheme colors = Theme.of(context).colorScheme;
      final bool selected = playback.selected?.id == recording.id;
      final bool available = recording.status != RecordingStatus.failed;
      return Padding(
        padding: EdgeInsets.only(bottom: metrics.itemGap),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? colors.surfaceContainer
                : colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(metrics.panelRadius),
            border: Border.all(
              color: selected ? colors.outline : colors.outlineVariant,
            ),
          ),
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
                          child: Text(
                            recording.title,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        SizedBox(width: metrics.itemGap),
                        Text(
                          audioTime(recording.durationMs),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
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
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        VelesIconButton(
                          icon: playback.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          label: playback.playing ? 'Пауза' : 'Воспроизвести',
                          isLoading: playback.preparing,
                          onPressed: playback.blocked ? null : playback.toggle,
                        ),
                        SizedBox(width: metrics.itemGap),
                        Expanded(
                          child: ListenableBuilder(
                            listenable: waveform,
                            builder: (BuildContext context, Widget? child) =>
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    WaveformSeekBar(
                                      controller: playback,
                                      waveform:
                                          waveform.recordingId == recording.id
                                          ? waveform.data
                                          : null,
                                    ),
                                    SizedBox(height: metrics.itemGap / 2),
                                    PlaybackToolbar(controller: playback),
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
                        ),
                      ],
                    ),
                  if (playback.blocked && available)
                    const Text('Прослушивание приостановлено на время записи.'),
                  if (recording.warning case final String warning)
                    Text(warning, style: Theme.of(context).textTheme.bodySmall),
                  if (playback.error case final String error)
                    Text(error, style: TextStyle(color: colors.error)),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
