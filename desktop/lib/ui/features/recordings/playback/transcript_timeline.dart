import 'dart:math' as math;

import 'package:veles_desktop/data/models/transcript_segment.dart';

/// Индекс исходных реплик; паузы не продлевают подсветку предыдущего текста.
class TranscriptTimeline {
  TranscriptTimeline(List<TranscriptSegment> source)
    : segments = List.unmodifiable(
        source.where((TranscriptSegment item) => item.text.trim().isNotEmpty),
      ) {
    double end = 0;
    for (final TranscriptSegment item in segments) {
      end = math.max(end, item.endSeconds);
      _latestEnds.add(end);
    }
  }

  final List<TranscriptSegment> segments;
  final List<double> _latestEnds = [];

  int anchorAt(double milliseconds) {
    final double seconds = milliseconds / 1000;
    int low = 0;
    int high = segments.length;
    while (low < high) {
      final int middle = (low + high) ~/ 2;
      if (segments[middle].startSeconds <= seconds) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }

  int? activeAt(double milliseconds) {
    final double seconds = milliseconds / 1000;
    for (int index = anchorAt(milliseconds); index >= 0; index--) {
      if (_latestEnds[index] <= seconds) break;
      if (segments[index].endSeconds > seconds) return index;
    }
    return null;
  }
}
