import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/rename_recording_dialog.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';

enum _RecordingAction { rename, delete }

class RecordingActions extends StatefulWidget {
  const RecordingActions({
    required this.recording,
    required this.onRename,
    required this.onDelete,
    this.enabled = true,
    super.key,
  });
  final AudioRecording recording;
  final Future<void> Function(String) onRename;
  final Future<void> Function() onDelete;
  final bool enabled;

  @override
  State<RecordingActions> createState() => _RecordingActionsState();
}

class _RecordingActionsState extends State<RecordingActions> {
  bool _open = false;

  Future<void> _select(BuildContext context, _RecordingAction action) async {
    switch (action) {
      case _RecordingAction.rename:
        final String? name = await showDialog<String>(
          context: context,
          builder: (_) => RenameRecordingDialog(recording: widget.recording),
        );
        if (name != null) await widget.onRename(name);
      case _RecordingAction.delete:
        final bool? confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Удалить запись?'),
            scrollable: true,
            content: Text(
              '«${widget.recording.title}»\n${RecordingDate.title(widget.recording.createdAt)}\n\n'
              'Аудиофайл и исходные дорожки будут удалены безвозвратно.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Отмена'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: const Text('Удалить'),
              ),
            ],
          ),
        );
        if (confirmed == true) await widget.onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    bool highlighted(Set<WidgetState> states) =>
        widget.enabled &&
        (_open ||
            states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.pressed));
    return Semantics(
      label: 'Действия с записью',
      child: PopupMenuButton<_RecordingAction>(
        tooltip: '',
        enabled: widget.enabled,
        padding: EdgeInsets.zero,
        icon: Icon(Icons.more_horiz, size: VelesMetrics.of(context).iconSize),
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => highlighted(states)
                ? colors.surfaceContainer
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => highlighted(states)
                ? colors.onSurface
                : colors.onSurfaceVariant,
          ),
        ),
        onOpened: () => setState(() => _open = true),
        onCanceled: () => setState(() => _open = false),
        onSelected: (_RecordingAction action) {
          setState(() => _open = false);
          _select(context, action);
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _RecordingAction.rename,
            enabled: widget.recording.status != RecordingStatus.failed,
            child: const Text('Переименовать…'),
          ),
          PopupMenuItem(
            value: _RecordingAction.delete,
            child: Text(
              'Удалить…',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
  }
}
