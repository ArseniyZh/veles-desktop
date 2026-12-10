import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/waveform_data.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';

class WaveformSeekBar extends StatefulWidget {
  const WaveformSeekBar({required this.controller, this.waveform, super.key});
  final PlaybackController controller;
  final WaveformData? waveform;

  @override
  State<WaveformSeekBar> createState() => _WaveformSeekBarState();
}

class _WaveformSeekBarState extends State<WaveformSeekBar>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _position = ValueNotifier<double>(0);
  final ValueNotifier<int> _second = ValueNotifier<int>(0);
  late final Ticker _ticker;
  WaveformData? _cachedWaveform;
  Float32List _bars = Float32List(0);
  int _barCount = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => _updatePosition());
    widget.controller.addListener(_sync);
    widget.controller.positionChanged.addListener(_updatePosition);
    _updatePosition();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(WaveformSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sync);
      oldWidget.controller.positionChanged.removeListener(_updatePosition);
      widget.controller.addListener(_sync);
      widget.controller.positionChanged.addListener(_updatePosition);
    }
    _sync();
  }

  void _sync() {
    if (!mounted) {
      return;
    }
    final bool animate =
        widget.controller.playing &&
        widget.controller.visible &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (animate && !_ticker.isActive) {
      _ticker.start();
    }
    if (!animate && _ticker.isActive) {
      _ticker.stop();
    }
    _updatePosition();
  }

  void _updatePosition() {
    if (!mounted) {
      return;
    }
    _position.value = widget.controller.positionMs;
    _second.value = _position.value ~/ 1000;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    widget.controller.positionChanged.removeListener(_updatePosition);
    _ticker.dispose();
    _position.dispose();
    _second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final VelesMetrics metrics = VelesMetrics.of(context);
    final PlaybackController controller = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double width = constraints.maxWidth;
            final int count = math.max(
              1,
              width ~/ (metrics.waveformBarWidth + metrics.waveformBarGap),
            );
            if (_cachedWaveform != widget.waveform || count != _barCount) {
              _cachedWaveform = widget.waveform;
              _barCount = count;
              _bars = widget.waveform?.bars(count) ?? Float32List(count);
            }
            double time(double x) =>
                (x / width).clamp(0, 1).toDouble() * controller.durationMs;
            final bool enabled =
                !controller.blocked &&
                !controller.preparing &&
                controller.durationMs > 0;
            return MouseRegion(
              cursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: enabled
                    ? (TapUpDetails details) => unawaited(
                        controller.seek(time(details.localPosition.dx)),
                      )
                    : null,
                onHorizontalDragStart: enabled
                    ? (DragStartDetails details) =>
                          controller.beginScrub(time(details.localPosition.dx))
                    : null,
                onHorizontalDragUpdate: enabled
                    ? (DragUpdateDetails details) =>
                          controller.updateScrub(time(details.localPosition.dx))
                    : null,
                onHorizontalDragEnd: enabled
                    ? (_) => unawaited(controller.endScrub())
                    : null,
                onHorizontalDragCancel: enabled
                    ? () => unawaited(controller.cancelScrub())
                    : null,
                child: Semantics(
                  label:
                      'Звуковая дорожка. Нажмите или перетащите для перемотки.',
                  child: RepaintBoundary(
                    child: SizedBox(
                      height: metrics.waveformHeight,
                      child: CustomPaint(
                        painter: _WaveformPainter(
                          bars: _bars,
                          position: _position,
                          durationMs: controller.durationMs,
                          active: colors.primary,
                          inactive: colors.outline,
                          barWidth: metrics.waveformBarWidth,
                          gap: metrics.waveformBarGap,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        SizedBox(height: metrics.itemGap / 2),
        ValueListenableBuilder<int>(
          valueListenable: _second,
          builder: (BuildContext context, int second, Widget? child) => Text(
            '${audioTime(second * 1000)} / ${audioTime(controller.durationMs)}',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.bars,
    required this.position,
    required this.durationMs,
    required this.active,
    required this.inactive,
    required this.barWidth,
    required this.gap,
  }) : super(repaint: position);
  final Float32List bars;
  final ValueListenable<double> position;
  final int durationMs;
  final Color active;
  final Color inactive;
  final double barWidth;
  final double gap;
  Size? _size;
  Path? _path;

  @override
  void paint(Canvas canvas, Size size) {
    if (_size != size || _path == null) {
      _size = size;
      final Path path = Path();
      for (int index = 0; index < bars.length; index++) {
        final double minimumHeight = math.min(barWidth, size.height);
        final double height =
            minimumHeight + (size.height - minimumHeight) * bars[index];
        path.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              index * (barWidth + gap),
              (size.height - height) / 2,
              barWidth,
              height,
            ),
            Radius.circular(barWidth / 2),
          ),
        );
      }
      _path = path;
    }
    canvas.drawPath(_path!, Paint()..color = inactive);
    final double progress = durationMs > 0
        ? (position.value / durationMs).clamp(0, 1)
        : 0;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    canvas.drawPath(_path!, Paint()..color = active);
    canvas.restore();
    final double x = (size.width * progress).clamp(
      barWidth / 2,
      math.max(barWidth / 2, size.width - barWidth / 2),
    );
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = active
        ..strokeWidth = barWidth / 2,
    );
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.bars != bars ||
      oldDelegate.position != position ||
      oldDelegate.durationMs != durationMs ||
      oldDelegate.barWidth != barWidth ||
      oldDelegate.gap != gap ||
      oldDelegate.active != active ||
      oldDelegate.inactive != inactive;
}
