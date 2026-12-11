import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_action_button.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_feed.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcription_button.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

class RecordingTranscriptControls extends StatefulWidget {
  const RecordingTranscriptControls({
    required this.recording,
    required this.transcription,
    required this.playback,
    this.onOpened,
    super.key,
  });
  final AudioRecording recording;
  final TranscriptionController transcription;
  final PlaybackController playback;
  final VoidCallback? onOpened;

  @override
  State<RecordingTranscriptControls> createState() =>
      _RecordingTranscriptControlsState();
}

class _RecordingTranscriptControlsState
    extends State<RecordingTranscriptControls> {
  final ValueNotifier<bool> _following = ValueNotifier<bool>(true);
  RecordingTranscript? _opened;
  String? _notice;
  bool _visible = false;
  bool _checking = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    widget.transcription.addListener(_transcriptionChanged);
  }

  @override
  void didUpdateWidget(RecordingTranscriptControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transcription != widget.transcription) {
      oldWidget.transcription.removeListener(_transcriptionChanged);
      widget.transcription.addListener(_transcriptionChanged);
    }
    if (oldWidget.recording.id != widget.recording.id ||
        oldWidget.transcription != widget.transcription) {
      _revision++;
      _following.value = true;
      _opened = null;
      _notice = null;
      _visible = false;
      _checking = false;
    }
  }

  void _transcriptionChanged() {
    if (!_checking) _updateText();
  }

  Future<void> _toggle() async {
    if (_visible) {
      _following.value = true;
      setState(() {
        _visible = false;
        _opened = null;
        _notice = null;
      });
      return;
    }
    if (_checking) return;
    final TranscriptionController controller = widget.transcription;
    final String id = widget.recording.id;
    if (controller.activeId == id) {
      _visible = true;
      _updateText();
      return;
    }
    final int revision = ++_revision;
    setState(() {
      _checking = true;
      _notice = null;
    });
    // load проверяет сохранённый JSON и соответствие WAV, не запуская распознавание.
    await controller.load(widget.recording);
    if (!mounted || revision != _revision) return;
    _checking = false;
    _visible = true;
    _updateText();
  }

  void _updateText() {
    final TranscriptionController controller = widget.transcription;
    final String id = widget.recording.id;
    final RecordingTranscript? previous = _opened;
    final RecordingTranscript? result = controller.result(id);
    setState(() {
      _opened = null;
      _notice = null;
      if (!_visible) return;
      if (result != null &&
          result.segments.any((segment) => segment.text.trim().isNotEmpty)) {
        _opened = result;
      } else if (controller.activeId == id) {
        _notice = 'Расшифровка ещё создаётся. Дождитесь завершения.';
      } else if (controller.error(id) != null) {
        _notice = 'Не удалось прочитать расшифровку. Попробуйте ещё раз.';
      } else if (result == null) {
        _notice =
            'Нажмите «Получить расшифровку» и выберите любой формат: '
            '«Обычный текст» или «Таймкоды и спикеры». '
            'Текст появится здесь автоматически.';
      } else {
        _notice =
            'В этой записи речь не обнаружена — текста для прослушивания нет.';
      }
    });
    if (_opened != null && !identical(previous, _opened)) {
      _following.value = true;
      widget.onOpened?.call();
    }
  }

  @override
  void dispose() {
    widget.transcription.removeListener(_transcriptionChanged);
    _following.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: _following,
          builder: (BuildContext context, bool following, Widget? child) {
            final Widget actions = Wrap(
              spacing: metrics.itemGap,
              runSpacing: metrics.itemGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TranscriptionButton(
                  recording: widget.recording,
                  controller: widget.transcription,
                ),
                TranscriptActionButton(
                  label: _visible ? 'Скрыть текст' : 'Слушать с текстом',
                  onPressed:
                      _checking ||
                          widget.transcription.loading(widget.recording.id)
                      ? null
                      : _toggle,
                ),
              ],
            );
            if (_opened == null) return actions;
            // Место в панели сохраняется, чтобы переключение слежения не меняло высоту ленты.
            final Widget returning = Visibility(
              visible: !following,
              maintainSize: true,
              maintainState: true,
              maintainAnimation: true,
              child: VelesButton(
                label: 'К текущему моменту',
                variant: VelesButtonVariant.ghost,
                onPressed: () => _following.value = true,
              ),
            );
            return LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double scale = MediaQuery.textScalerOf(context).scale(1);
                if (constraints.maxWidth <
                    metrics.transcriptActionsBreakpoint * scale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      actions,
                      Align(alignment: Alignment.centerRight, child: returning),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: actions),
                    SizedBox(width: metrics.itemGap),
                    returning,
                  ],
                );
              },
            );
          },
        ),
        if (_notice case final String notice) ...[
          SizedBox(height: metrics.itemGap),
          Text(
            notice,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (_opened case final RecordingTranscript transcript) ...[
          SizedBox(height: metrics.itemGap),
          TranscriptFeed(
            key: ValueKey<String>(widget.recording.id),
            transcript: transcript,
            playback: widget.playback,
            following: _following,
          ),
        ],
      ],
    );
  }
}
