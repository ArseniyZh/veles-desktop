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
    this.onImport,
    this.importing = false,
    this.importError,
    super.key,
  });
  final RecordingSnapshot snapshot;
  final VoidCallback? onToggle;
  final VoidCallback? onImport;
  final bool importing;
  final String? importError;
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
    final Widget recordAction = VelesButton(
      label: pending
          ? 'Подождите…'
          : recording
          ? 'Остановить и сохранить'
          : 'Начать запись',
      onPressed: pending ? null : onToggle,
      isLoading: pending,
    );
    final ButtonStyle actionStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, metrics.controlHeight - metrics.itemGap / 2),
      ),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: metrics.controlPaddingHorizontal,
          vertical: metrics.controlPaddingVertical / 2,
        ),
      ),
      textStyle: WidgetStatePropertyAll(theme.textTheme.bodyMedium),
    );
    final Widget actions = Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: actionStyle.merge(theme.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: actionStyle
              .copyWith(
                side: WidgetStatePropertyAll(
                  BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              )
              .merge(theme.outlinedButtonTheme.style),
        ),
      ),
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            recordAction,
            SizedBox(height: metrics.itemGap),
            VelesButton(
              label: importing ? 'Добавляем аудио…' : 'Добавить аудио',
              variant: VelesButtonVariant.secondary,
              isLoading: importing,
              onPressed: onImport,
            ),
          ],
        ),
      ),
    );
    return VelesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double scale = MediaQuery.textScalerOf(context).scale(1);
              if (constraints.maxWidth <
                  metrics.recordingPanelBreakpoint * scale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    details,
                    SizedBox(height: metrics.sectionGap),
                    actions,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: details),
                  SizedBox(width: metrics.sectionGap),
                  actions,
                ],
              );
            },
          ),
          if (importError case final String message) ...[
            SizedBox(height: metrics.itemGap),
            Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
