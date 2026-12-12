import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_controls.dart';
import 'package:veles_desktop/ui/features/recordings/components/recordings_header.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';
import 'package:veles_desktop/ui/features/recordings/recording_timeline.dart';
import 'package:veles_desktop/ui/features/settings/settings_page.dart';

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
  final ScrollController _scroll = ScrollController();
  String? _revealId;
  bool _settingsOpen = false;

  Future<void> _openSettings() async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => const SettingsPage(),
        ),
      );
    } finally {
      _settingsOpen = false;
    }
  }

  Future<void> _addAudio() async {
    final added = await widget.controller.importAudio();
    if (!mounted || added == null || !_scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(_scroll.position.minScrollExtent);
    } else {
      await _scroll.animateTo(
        _scroll.position.minScrollExtent,
        duration: VelesMetrics.of(context).motion,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _revealCard(String id, BuildContext cardContext) {
    if (_revealId != id) return;
    // onEnd вызывается до финального layout AnimatedSize; измеряем уже раскрытую карточку.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !cardContext.mounted || _revealId != id) return;
      _revealId = null;
      if (!_scroll.hasClients ||
          !widget.controller.playback.expanded ||
          widget.controller.playback.selected?.id != id) {
        return;
      }
      final RenderObject? object = cardContext.findRenderObject();
      if (object is! RenderBox || !object.attached) return;
      final RenderAbstractViewport? viewport = RenderAbstractViewport.maybeOf(
        object,
      );
      if (viewport == null) return;
      final ScrollPosition position = _scroll.position;
      final VelesMetrics metrics = VelesMetrics.of(context);
      final double start = viewport.getOffsetToReveal(object, 0).offset;
      final double top = start - metrics.pagePadding;
      final double bottom = start + object.size.height + metrics.pagePadding;
      final double target;
      if (bottom - top > position.viewportDimension || top < position.pixels) {
        target = top;
      } else if (bottom > position.pixels + position.viewportDimension) {
        target = bottom - position.viewportDimension;
      } else {
        return;
      }
      final double offset = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(offset);
      } else {
        unawaited(
          position.animateTo(
            offset,
            duration: metrics.transcriptMotion,
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.onSettings = () => unawaited(_openSettings());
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
    widget.controller.onSettings = null;
    _dayTimer?.cancel();
    _scroll.dispose();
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
      final Widget content = SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: metrics.contentWidth),
            child: CustomScrollView(
              controller: _scroll,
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
                                  Row(
                                    children: [
                                      Expanded(
                                        child: RecordingsHeader(
                                          snapshot: snapshot,
                                          ready: controller.initialized,
                                        ),
                                      ),
                                      VelesIconButton(
                                        key: const ValueKey<String>(
                                          'open-settings',
                                        ),
                                        label: 'Настройки',
                                        icon: Icons.settings_outlined,
                                        variant: VelesIconButtonVariant.plain,
                                        onPressed: () =>
                                            unawaited(_openSettings()),
                                      ),
                                    ],
                                  ),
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
                                    importing: controller.importing,
                                    onImport: controller.canImport
                                        ? _addAudio
                                        : null,
                                    importError: controller.importError,
                                    onSourceChanged:
                                        controller.initialized &&
                                            !controller.busy &&
                                            snapshot.completed == null
                                        ? controller.setSourceEnabled
                                        : null,
                                    onToggle:
                                        controller.initialized &&
                                            !controller.busy &&
                                            !snapshot.dictationBusy &&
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
                              'Пока нет записей. Начните запись или добавьте аудиофайл.',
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
                            onSelect: () {
                              _revealId =
                                  controller.playback.expanded &&
                                      controller.playback.selected?.id ==
                                          recording.id
                                  ? null
                                  : recording.id;
                              unawaited(controller.togglePlayer(recording));
                            },
                            onTranscriptOpened: () => _revealId = recording.id,
                            onResizeEnd: (BuildContext cardContext) =>
                                _revealCard(recording.id, cardContext),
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
      return ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: NotificationListener<UserScrollNotification>(
          onNotification: (UserScrollNotification notification) {
            if (notification.depth == 0 &&
                notification.direction != ScrollDirection.idle) {
              _revealId = null;
            }
            return false;
          },
          child: content,
        ),
      );
    },
  );
}
