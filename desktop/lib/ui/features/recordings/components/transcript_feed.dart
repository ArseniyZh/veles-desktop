import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_cue.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_list_layout.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/transcript_timeline.dart';

class TranscriptFeed extends StatefulWidget {
  const TranscriptFeed({
    required this.transcript,
    required this.playback,
    required this.following,
    super.key,
  });
  final RecordingTranscript transcript;
  final PlaybackController playback;
  final ValueNotifier<bool> following;

  @override
  State<TranscriptFeed> createState() => _TranscriptFeedState();
}

class _TranscriptFeedState extends State<TranscriptFeed>
    with SingleTickerProviderStateMixin {
  static const double _scrollTolerance = 0.5;
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);
  late final AnimationController _scrollAnimation;
  double _scrollStart = 0;
  double _scrollEnd = 0;
  late TranscriptTimeline _timeline;
  TranscriptListLayout? _layout;
  bool get _following => widget.following.value;
  bool _followScheduled = false;
  bool _canSeek = false;
  bool _wasPlaying = false;
  int? _active;
  int _anchor = -1;
  double? _lastTarget;

  @override
  void initState() {
    super.initState();
    _scrollAnimation = AnimationController(vsync: this)
      ..addListener(_animateScroll);
    _timeline = TranscriptTimeline(widget.transcript.segments);
    widget.playback.addListener(_sync);
    widget.playback.positionChanged.addListener(_sync);
    widget.following.addListener(_followChanged);
    _readPosition();
  }

  @override
  void didUpdateWidget(TranscriptFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.following != widget.following) {
      oldWidget.following.removeListener(_followChanged);
      widget.following.addListener(_followChanged);
    }
    if (oldWidget.playback != widget.playback) {
      oldWidget.playback.removeListener(_sync);
      oldWidget.playback.positionChanged.removeListener(_sync);
      widget.playback.addListener(_sync);
      widget.playback.positionChanged.addListener(_sync);
    }
    if (oldWidget.transcript != widget.transcript) {
      _timeline = TranscriptTimeline(widget.transcript.segments);
      _layout = null;
      _lastTarget = null;
      _scrollAnimation.stop();
      final RecordingTranscript transcript = widget.transcript;
      // Слежение принадлежит родителю: уведомляем его после завершения build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(widget.transcript, transcript)) {
          _resumeFollowing();
        }
      });
    }
    _readPosition();
  }

  void _readPosition() {
    final PlaybackController player = widget.playback;
    final double position = player.positionMs;
    _active = _timeline.activeAt(position);
    _anchor = _active ?? _timeline.anchorAt(position);
    _wasPlaying = player.playing;
    _canSeek =
        !player.blocked &&
        !player.preparing &&
        player.error == null &&
        player.selected?.id == widget.transcript.recordingId;
  }

  void _sync() {
    final int? previous = _active;
    final int anchor = _anchor;
    final bool canSeek = _canSeek;
    final bool resumed = !_wasPlaying && widget.playback.playing;
    _readPosition();
    if (resumed) {
      widget.following.value = true;
      _lastTarget = null;
    }
    if (resumed ||
        previous != _active ||
        anchor != _anchor ||
        canSeek != _canSeek) {
      setState(() {});
      _scheduleFollow();
    }
  }

  void _scheduleFollow() {
    if (!_following || _followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (!mounted || !_following || !_scroll.hasClients) return;
      final double? target = _targetOffset();
      if (target == null) return;
      if (_lastTarget == target &&
          (_scrollAnimation.isAnimating ||
              (_scroll.position.pixels - target).abs() < _scrollTolerance)) {
        return;
      }
      _lastTarget = target;
      _scrollAnimation.stop();
      final Duration duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : VelesMetrics.of(context).transcriptMotion;
      if (duration == Duration.zero ||
          (_scroll.position.pixels - target).abs() < _scrollTolerance) {
        _scroll.jumpTo(target);
      } else {
        _scrollStart = _scroll.position.pixels;
        _scrollEnd = target;
        _scrollAnimation.duration = duration;
        unawaited(_scrollAnimation.forward(from: 0));
      }
    });
  }

  double? _targetOffset() {
    final TranscriptListLayout? layout = _layout;
    if (layout == null ||
        _timeline.segments.isEmpty ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions) {
      return null;
    }
    final int index = math.max(0, _anchor);
    final double viewport = _scroll.position.viewportDimension;
    // Полная высота известна из измерений: оценка lazy-списка может быть ещё неточной.
    final double maximum = math.max(0, layout.offsets.last - viewport);
    return (layout.offsets[index] +
            math.min(layout.extent(index), viewport) / 2 -
            viewport / 2)
        .clamp(0, maximum);
  }

  void _animateScroll() {
    if (!_following || !_scroll.hasClients) {
      _scrollAnimation.stop();
      return;
    }
    // animateTo блокирует клики по строкам; jumpTo с собственным tween сохраняет интерактивность.
    final double progress = Curves.easeOutCubic.transform(
      _scrollAnimation.value,
    );
    _scroll.jumpTo(_scrollStart + (_scrollEnd - _scrollStart) * progress);
  }

  void _followChanged() {
    if (_following) {
      _lastTarget = null;
      // Возврат может прийти извне без перестроения родителя; нужен кадр для прокрутки.
      setState(() {});
      _scheduleFollow();
    } else {
      _scrollAnimation.stop();
    }
  }

  void _resumeFollowing() {
    widget.following.value = true;
    _lastTarget = null;
    _scheduleFollow();
  }

  @override
  void dispose() {
    widget.playback.removeListener(_sync);
    widget.playback.positionChanged.removeListener(_sync);
    widget.following.removeListener(_followChanged);
    _scrollAnimation.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        final TextDirection direction = Directionality.of(context);
        final Locale? locale = Localizations.maybeLocaleOf(context);
        final TextStyle body = TranscriptCue.bodyStyle(context);
        final TextStyle caption = theme.textTheme.labelSmall!;
        final TranscriptListLayout? previous = _layout;
        if (previous == null ||
            previous.width != constraints.maxWidth ||
            previous.scaler != scaler ||
            previous.direction != direction ||
            previous.locale != locale ||
            previous.body != body ||
            previous.caption != caption ||
            previous.metrics != metrics) {
          _layout = TranscriptListLayout(
            width: constraints.maxWidth,
            scaler: scaler,
            direction: direction,
            locale: locale,
            body: body,
            caption: caption,
            metrics: metrics,
            segments: _timeline.segments,
          );
          _lastTarget = null;
        }
        final TranscriptListLayout layout = _layout!;
        final double height = math.min(
          metrics.transcriptViewportHeight,
          layout.offsets.last,
        );
        _scheduleFollow();
        return SizedBox(
          height: height,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (ScrollMetricsNotification notification) {
              if (notification.depth == 0) {
                _scheduleFollow();
              }
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (ScrollNotification notification) {
                if (notification.depth != 0) return false;
                if (notification is ScrollUpdateNotification) {
                  final bool manual =
                      notification.dragDetails != null ||
                      _scroll.position.userScrollDirection !=
                          ScrollDirection.idle;
                  if (manual &&
                      (notification.scrollDelta ?? 0) != 0 &&
                      _following) {
                    widget.following.value = false;
                    _scrollAnimation.stop();
                  }
                } else if (notification is ScrollEndNotification &&
                    !_following) {
                  final double? target = _targetOffset();
                  if (target != null &&
                      (_scroll.position.pixels - target).abs() <
                          _scrollTolerance) {
                    widget.following.value = true;
                  }
                }
                return false;
              },
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(scrollbars: false),
                child: ListView.builder(
                  key: const ValueKey<String>('transcript-feed-list'),
                  controller: _scroll,
                  primary: false,
                  padding: EdgeInsets.zero,
                  itemCount: _timeline.segments.length,
                  itemExtentBuilder: (int index, _) =>
                      index < _timeline.segments.length
                      ? layout.extent(index)
                      : null,
                  itemBuilder: (BuildContext context, int index) {
                    final TranscriptSegment segment = _timeline.segments[index];
                    return TranscriptCue(
                      key: ValueKey<int>(index),
                      segment: segment,
                      active: index == _active,
                      onTap: _canSeek
                          ? () {
                              _resumeFollowing();
                              // Плеер принимает целые миллисекунды: не переходим раньше начала реплики.
                              unawaited(
                                widget.playback.seek(
                                  (segment.startSeconds * 1000).ceilToDouble(),
                                ),
                              );
                            }
                          : null,
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
