import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

class TranscriptionButton extends StatelessWidget {
  const TranscriptionButton({
    required this.recording,
    required this.controller,
    super.key,
  });
  final AudioRecording recording;
  final TranscriptionController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, Widget? child) {
      final RecordingTranscript? result = controller.result(recording.id);
      final bool processing = controller.activeId == recording.id;
      final bool loading = controller.loading(recording.id);
      final String label;
      if (processing) {
        label = controller.phase == TranscriptionPhase.recognizing
            ? 'Расшифровываем…'
            : 'Подготавливаем аудио…';
      } else if (loading) {
        label = 'Проверяем расшифровку…';
      } else if (result == null) {
        label = 'Получить расшифровку';
      } else {
        label = result.hasSpeech
            ? 'Показать расшифровку'
            : 'Речь не обнаружена';
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VelesButton(
            label: label,
            variant: VelesButtonVariant.secondary,
            isLoading: processing || loading,
            icon: Icons.description_outlined,
            onPressed:
                controller.canRequest &&
                    !loading &&
                    (result == null || result.hasSpeech)
                ? () => controller.request(recording)
                : null,
          ),
          if (controller.error(recording.id) case final String error) ...[
            SizedBox(height: VelesMetrics.of(context).itemGap),
            Text(
              error,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      );
    },
  );
}
