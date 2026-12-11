import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_cue.dart';

/// Точные высоты позволяют перейти к далёкой реплике, не создавая все виджеты ленты.
class TranscriptListLayout {
  TranscriptListLayout({
    required this.width,
    required this.scaler,
    required this.direction,
    required this.locale,
    required this.body,
    required this.caption,
    required this.metrics,
    required List<TranscriptSegment> segments,
  }) {
    final TextPainter painter = TextPainter(
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
    );
    try {
      for (final TranscriptSegment segment in segments) {
        double height = metrics.itemGap * 2 + metrics.itemGap / 2;
        for (final (String text, TextStyle style) in [
          (TranscriptCue.caption(segment), caption),
          (segment.text.trim(), body),
        ]) {
          painter.text = TextSpan(text: text, style: style);
          painter.layout(
            maxWidth: (width - metrics.controlPaddingHorizontal * 2).clamp(
              1,
              double.infinity,
            ),
          );
          height += painter.height;
        }
        offsets.add(offsets.last + height);
      }
    } finally {
      painter.dispose();
    }
  }

  final double width;
  final TextScaler scaler;
  final TextDirection direction;
  final Locale? locale;
  final TextStyle body;
  final TextStyle caption;
  final VelesMetrics metrics;
  final List<double> offsets = [0];

  double extent(int index) => offsets[index + 1] - offsets[index];
}
