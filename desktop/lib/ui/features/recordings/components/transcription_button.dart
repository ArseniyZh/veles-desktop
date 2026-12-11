import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_action_button.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

class TranscriptionButton extends StatefulWidget {
  const TranscriptionButton({
    required this.recording,
    required this.controller,
    super.key,
  });
  final AudioRecording recording;
  final TranscriptionController controller;

  @override
  State<TranscriptionButton> createState() => _TranscriptionButtonState();
}

class _TranscriptionButtonState extends State<TranscriptionButton> {
  final GlobalKey<PopupMenuButtonState<TranscriptFormat>> _menu =
      GlobalKey<PopupMenuButtonState<TranscriptFormat>>();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (BuildContext context, Widget? child) {
      final TranscriptionController controller = widget.controller;
      final AudioRecording recording = widget.recording;
      final ThemeData theme = Theme.of(context);
      final VelesMetrics metrics = VelesMetrics.of(context);
      final RecordingTranscript? result = controller.result(recording.id);
      final bool processing = controller.activeId == recording.id;
      final bool loading = controller.loading(recording.id);
      final String label;
      if (processing) {
        label = switch (controller.phase) {
          TranscriptionPhase.diarizing => 'Определяем спикеров…',
          TranscriptionPhase.recognizing => 'Расшифровываем…',
          TranscriptionPhase.saving => 'Сохраняем расшифровку…',
          _ => 'Подготавливаем аудио…',
        };
      } else if (result == null) {
        label = 'Получить расшифровку';
      } else {
        label = result.hasSpeech
            ? 'Показать расшифровку'
            : 'Речь не обнаружена';
      }
      final bool enabled =
          controller.canRequest &&
          !loading &&
          (result == null || result.hasSpeech);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PopupMenuButton<TranscriptFormat>(
            key: _menu,
            tooltip: '',
            enabled: enabled,
            onSelected: (TranscriptFormat format) =>
                controller.request(recording, format: format),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: TranscriptFormat.plain,
                child: Text('Обычный текст'),
              ),
              PopupMenuItem(
                value: TranscriptFormat.speakers,
                child: Text('Таймкоды и спикеры'),
              ),
            ],
            child: TranscriptActionButton(
              label: label,
              isLoading: processing,
              trailingIcon: processing ? null : Icons.expand_more,
              onPressed: enabled
                  ? () => _menu.currentState?.showButtonMenu()
                  : null,
            ),
          ),
          if (controller.error(recording.id) case final String error) ...[
            SizedBox(height: metrics.itemGap),
            Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      );
    },
  );
}
