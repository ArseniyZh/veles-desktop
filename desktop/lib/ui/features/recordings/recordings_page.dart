import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_controls.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';

class RecordingsPage extends StatelessWidget {
  const RecordingsPage({required this.controller, super.key});
  final RecordingController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, Widget? child) {
      final VelesMetrics metrics = VelesMetrics.of(context);
      return SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: metrics.contentWidth),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.all(metrics.pagePadding),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Veles',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        SizedBox(height: metrics.itemGap),
                        const Text(
                          'Управление записью доступно в строке меню macOS.',
                        ),
                        SizedBox(height: metrics.sectionGap),
                        if (controller.error case final String error) ...[
                          SelectableText(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                          SizedBox(height: metrics.itemGap),
                        ],
                        ValueListenableBuilder<RecordingSnapshot>(
                          valueListenable: controller.capture,
                          builder:
                              (
                                BuildContext context,
                                RecordingSnapshot snapshot,
                                Widget? child,
                              ) => RecordingControls(
                                snapshot: snapshot,
                                onToggle:
                                    controller.initialized &&
                                        !controller.busy &&
                                        snapshot.completed == null
                                    ? controller.toggle
                                    : null,
                              ),
                        ),
                        SizedBox(height: metrics.sectionGap),
                        Text(
                          'Все записи',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (controller.recordings.isEmpty)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: metrics.sectionGap,
                            ),
                            child: const Text(
                              'Пока нет записей. Начните запись, чтобы сохранить разговор.',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    metrics.pagePadding,
                    0,
                    metrics.pagePadding,
                    metrics.pagePadding,
                  ),
                  sliver: SliverList.builder(
                    itemCount: controller.recordings.length,
                    itemBuilder: (BuildContext context, int index) {
                      final AudioRecording item = controller.recordings[index];
                      return RecordingCard(
                        key: ValueKey<String>(item.id),
                        recording: item,
                        playback: controller.playback,
                        waveform: controller.waveform,
                        onSelect: () => controller.select(item),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
