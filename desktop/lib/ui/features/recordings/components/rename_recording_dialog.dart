import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/ui/core/components/veles_text_field.dart';

class RenameRecordingDialog extends StatefulWidget {
  const RenameRecordingDialog({required this.recording, super.key});
  final AudioRecording recording;

  @override
  State<RenameRecordingDialog> createState() => _RenameRecordingDialogState();
}

class _RenameRecordingDialogState extends State<RenameRecordingDialog> {
  static const double _contentWidth = 360;
  late final TextEditingController _name;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.recording.title);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String extension = p
        .extension(widget.recording.audioFileName)
        .toLowerCase();
    final String? error = RecordingFileName.errorFor(_name.text, extension);
    return AlertDialog(
      title: const Text('Переименовать запись'),
      scrollable: true,
      content: SizedBox(
        width: _contentWidth,
        child: VelesTextField(
          label: 'Название',
          controller: _name,
          onChanged: (_) => setState(() {}),
          errorText: error,
          helperText: error == null
              ? 'Файл: ${RecordingFileName.renamed(widget.recording.audioFileName, _name.text)}'
              : 'Расширение $extension сохраняется.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: error == null
              ? () => Navigator.of(context).pop(_name.text)
              : null,
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
