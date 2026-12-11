import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_controls.dart';
import 'package:veles_desktop/ui/features/recordings/components/recordings_header.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';
import 'package:veles_desktop/ui/features/recordings/recording_timeline.dart';

class RecordingsPage extends StatefulWidget {
  const RecordingsPage({
    required this.controller,
    this.now = DateTime.now,
    super.key,
  });
  final RecordingController controller;
  final DateTime Function() now;

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage>
    with WidgetsBindingObserver {
  Timer? _dayTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleDay();
  }

  void _scheduleDay() {
    _dayTimer?.cancel();
    final DateTime now = widget.now().toLocal();
    final DateTime midnight = DateTime(now.year, now.month, now.day + 1);
    _dayTimer = Timer(midnight.difference(now), () {
      if (!mounted) return;
      setState(() {});
      _scheduleDay();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {});
      _scheduleDay();
    }
  }

  @override
  void dispose() {
    _dayTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (BuildContext context, Widget? child) {
      final RecordingController controller = widget.controller;
      final VelesMetrics metrics = VelesMetrics.of(context);
      final ThemeData theme = Theme.of(context);
      final RecordingTimeline timeline = RecordingTimeline(
        controller.recordings,
      );
      final DateTime now = widget.now();
      final int count = controller.recordings.length;
      final int lastDigits = count % 100;
      final String noun = lastDigits >= 11 && lastDigits <= 14
          ? 'записей'
          : switch (count % 10) {
              1 => 'запись',
              2 || 3 || 4 => 'записи',
              _ => 'записей',
            };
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
                        ValueListenableBuilder<RecordingSnapshot>(
                          valueListenable: controller.capture,
                          builder:
                              (
                                BuildContext context,
                                RecordingSnapshot snapshot,
                                Widget? child,
                              ) => Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  RecordingsHeader(
                                    snapshot: snapshot,
                                    ready: controller.initialized,
                                  ),
                                  SizedBox(height: metrics.sectionGap),
                                  if (controller.error
                                      case final String error) ...[
                                    SelectableText(
                                      error,
                                      style: TextStyle(
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                    SizedBox(height: metrics.itemGap),
                                  ],
                                  RecordingControls(
                                    snapshot: snapshot,
                                    onSourceChanged:
                                        controller.initialized &&
                                            !controller.busy &&
                                            snapshot.completed == null
                                        ? controller.setSourceEnabled
                                        : null,
                                    onToggle:
                                        controller.initialized &&
                                            !controller.busy &&
                                            snapshot.completed == null
                                        ? controller.toggle
                                        : null,
                                  ),
                                ],
                              ),
                        ),
                        SizedBox(height: metrics.sectionGap),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Все записи',
                                style: theme.textTheme.titleLarge,
                              ),
                            ),
                            SizedBox(width: metrics.itemGap),
                            Text(
                              '$count $noun',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        if (controller.recordings.isEmpty)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: metrics.sectionGap,
                            ),
                            child: Text(
                              'Пока нет записей. Начните запись, чтобы сохранить разговор.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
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
                    itemCount: timeline.entries.length,
                    findChildIndexCallback: (Key key) => key is ValueKey<String>
                        ? timeline.indices[key.value]
                        : null,
                    itemBuilder: (BuildContext context, int index) {
                      final RecordingEntry entry = timeline.entries[index];
                      return switch (entry) {
                        RecordingDay(:final date) => Padding(
                          key: ValueKey<String>(entry.key),
                          padding: EdgeInsets.only(
                            top: index == 0 ? 0 : metrics.sectionGap,
                            bottom: metrics.itemGap,
                          ),
                          child: Text(
                            RecordingDate.group(date, now),
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        RecordingItem(
                          :final recording,
                          :final first,
                          :final last,
                        ) =>
                          RecordingCard(
                            key: ValueKey<String>(entry.key),
                            recording: recording,
                            playback: controller.playback,
                            waveform: controller.waveform,
                            transcription: controller.transcription,
                            firstInDay: first,
                            lastInDay: last,
                            onSelect: () => controller.togglePlayer(recording),
                            onRename: (String name) =>
                                controller.rename(recording, name),
                            onDelete: () => controller.delete(recording),
                            actionsEnabled:
                                controller.initialized &&
                                !controller.busy &&
                                controller.transcription.activeId !=
                                    recording.id,
                          ),
                      };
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
