import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';

class TranscriptCue extends StatelessWidget {
  const TranscriptCue({
    required this.segment,
    required this.active,
    required this.onTap,
    super.key,
  });

  final TranscriptSegment segment;
  final bool active;
  final VoidCallback? onTap;

  static String caption(TranscriptSegment segment) {
    final String speaker = switch (segment.attribution) {
      SpeakerAttribution(:final int id) => 'Спикер $id',
      OverlappingSpeech() => 'Одновременная речь',
    };
    return '${audioTime((segment.startSeconds * 1000).floor())} · $speaker';
  }

  static TextStyle bodyStyle(BuildContext context) {
    final TextStyle body = Theme.of(context).textTheme.bodyLarge!;
    return body.copyWith(
      fontSize: body.fontSize! * VelesMetrics.of(context).transcriptFocusScale,
      fontWeight: FontWeight.w600,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VelesMetrics metrics = VelesMetrics.of(context);
    final Duration motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : metrics.transcriptMotion;
    return Semantics(
      selected: active,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(metrics.radius),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: metrics.controlPaddingHorizontal,
            vertical: metrics.itemGap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                caption(segment),
                textAlign: TextAlign.left,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(height: metrics.itemGap / 2),
              // Размер строки рассчитан для крупного текста: масштаб не меняет переносы и высоту.
              AnimatedScale(
                scale: active ? 1 : 1 / metrics.transcriptFocusScale,
                alignment: Alignment.centerLeft,
                duration: motion,
                curve: Curves.easeOutCubic,
                child: AnimatedDefaultTextStyle(
                  duration: motion,
                  curve: Curves.easeOutCubic,
                  style: bodyStyle(context).copyWith(
                    color: active
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  child: Text(segment.text.trim(), textAlign: TextAlign.left),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
