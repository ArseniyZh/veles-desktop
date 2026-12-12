import 'package:material_ui/material_ui.dart';

@immutable
class VelesMetrics extends ThemeExtension<VelesMetrics> {
  const VelesMetrics({
    this.controlHeight = 36,
    this.controlPaddingHorizontal = 12,
    this.controlPaddingVertical = 8,
    this.iconSize = 16,
    this.statusDotSize = 6,
    this.panelPadding = 12,
    this.itemGap = 8,
    this.sectionGap = 16,
    this.pagePadding = 16,
    this.radius = 8,
    this.panelRadius = 12,
    this.contentWidth = 840,
    this.playbackVolumeWidth = 108,
    this.waveformBarWidth = 2,
    this.waveformBarGap = 2,
    this.audioLevelHeight = 4,
    this.brandIconSize = 40,
    this.playbackButtonSize = 40,
    this.waveformHeight = 48,
    this.transcriptViewportHeight = 280,
    this.transcriptFocusScale = 1.2,
    this.transcriptActionsBreakpoint = 620,
    this.transcriptMotion = const Duration(milliseconds: 300),
    this.audioLevelWidth = 80,
    this.dictationShortcutWidth = 220,
    this.recordingPanelBreakpoint = 620,
    this.playbackVolumeScale = 0.7,
    this.motion = const Duration(milliseconds: 150),
  });

  final double controlHeight;
  final double controlPaddingHorizontal;
  final double controlPaddingVertical;
  final double iconSize;
  final double statusDotSize;
  final double panelPadding;
  final double itemGap;
  final double sectionGap;
  final double pagePadding;
  final double radius;
  final double panelRadius;
  final double contentWidth;
  final double playbackVolumeWidth;
  final double waveformBarWidth;
  final double waveformBarGap;
  final double audioLevelHeight;
  final double brandIconSize;
  final double playbackButtonSize;
  final double waveformHeight;
  final double transcriptViewportHeight;
  final double transcriptFocusScale;
  final double transcriptActionsBreakpoint;
  final Duration transcriptMotion;
  final double audioLevelWidth;
  final double dictationShortcutWidth;
  final double recordingPanelBreakpoint;
  final double playbackVolumeScale;
  final Duration motion;

  static VelesMetrics of(BuildContext context) {
    final VelesMetrics? metrics = Theme.of(context).extension<VelesMetrics>();
    if (metrics == null) {
      throw FlutterError('Для компонентов Veles требуется тема VelesTheme.');
    }
    return metrics;
  }

  @override
  VelesMetrics copyWith({
    double? controlHeight,
    double? controlPaddingHorizontal,
    double? controlPaddingVertical,
    double? iconSize,
    double? statusDotSize,
    double? panelPadding,
    double? itemGap,
    double? sectionGap,
    double? pagePadding,
    double? radius,
    double? panelRadius,
    double? contentWidth,
    double? playbackVolumeWidth,
    double? waveformBarWidth,
    double? waveformBarGap,
    double? audioLevelHeight,
    double? brandIconSize,
    double? playbackButtonSize,
    double? waveformHeight,
    double? transcriptViewportHeight,
    double? transcriptFocusScale,
    double? transcriptActionsBreakpoint,
    Duration? transcriptMotion,
    double? audioLevelWidth,
    double? dictationShortcutWidth,
    double? recordingPanelBreakpoint,
    double? playbackVolumeScale,
    Duration? motion,
  }) => VelesMetrics(
    controlHeight: controlHeight ?? this.controlHeight,
    controlPaddingHorizontal:
        controlPaddingHorizontal ?? this.controlPaddingHorizontal,
    controlPaddingVertical:
        controlPaddingVertical ?? this.controlPaddingVertical,
    iconSize: iconSize ?? this.iconSize,
    statusDotSize: statusDotSize ?? this.statusDotSize,
    panelPadding: panelPadding ?? this.panelPadding,
    itemGap: itemGap ?? this.itemGap,
    sectionGap: sectionGap ?? this.sectionGap,
    pagePadding: pagePadding ?? this.pagePadding,
    radius: radius ?? this.radius,
    panelRadius: panelRadius ?? this.panelRadius,
    contentWidth: contentWidth ?? this.contentWidth,
    playbackVolumeWidth: playbackVolumeWidth ?? this.playbackVolumeWidth,
    waveformBarWidth: waveformBarWidth ?? this.waveformBarWidth,
    waveformBarGap: waveformBarGap ?? this.waveformBarGap,
    audioLevelHeight: audioLevelHeight ?? this.audioLevelHeight,
    brandIconSize: brandIconSize ?? this.brandIconSize,
    playbackButtonSize: playbackButtonSize ?? this.playbackButtonSize,
    waveformHeight: waveformHeight ?? this.waveformHeight,
    transcriptViewportHeight:
        transcriptViewportHeight ?? this.transcriptViewportHeight,
    transcriptFocusScale: transcriptFocusScale ?? this.transcriptFocusScale,
    transcriptActionsBreakpoint:
        transcriptActionsBreakpoint ?? this.transcriptActionsBreakpoint,
    transcriptMotion: transcriptMotion ?? this.transcriptMotion,
    audioLevelWidth: audioLevelWidth ?? this.audioLevelWidth,
    dictationShortcutWidth:
        dictationShortcutWidth ?? this.dictationShortcutWidth,
    recordingPanelBreakpoint:
        recordingPanelBreakpoint ?? this.recordingPanelBreakpoint,
    playbackVolumeScale: playbackVolumeScale ?? this.playbackVolumeScale,
    motion: motion ?? this.motion,
  );

  @override
  VelesMetrics lerp(VelesMetrics? other, double t) {
    if (other == null) return this;
    return VelesMetrics(
      controlHeight: controlHeight + (other.controlHeight - controlHeight) * t,
      controlPaddingHorizontal:
          controlPaddingHorizontal +
          (other.controlPaddingHorizontal - controlPaddingHorizontal) * t,
      controlPaddingVertical:
          controlPaddingVertical +
          (other.controlPaddingVertical - controlPaddingVertical) * t,
      iconSize: iconSize + (other.iconSize - iconSize) * t,
      statusDotSize: statusDotSize + (other.statusDotSize - statusDotSize) * t,
      panelPadding: panelPadding + (other.panelPadding - panelPadding) * t,
      itemGap: itemGap + (other.itemGap - itemGap) * t,
      sectionGap: sectionGap + (other.sectionGap - sectionGap) * t,
      pagePadding: pagePadding + (other.pagePadding - pagePadding) * t,
      radius: radius + (other.radius - radius) * t,
      panelRadius: panelRadius + (other.panelRadius - panelRadius) * t,
      contentWidth: contentWidth + (other.contentWidth - contentWidth) * t,
      playbackVolumeWidth:
          playbackVolumeWidth +
          (other.playbackVolumeWidth - playbackVolumeWidth) * t,
      waveformBarWidth:
          waveformBarWidth + (other.waveformBarWidth - waveformBarWidth) * t,
      waveformBarGap:
          waveformBarGap + (other.waveformBarGap - waveformBarGap) * t,
      audioLevelHeight:
          audioLevelHeight + (other.audioLevelHeight - audioLevelHeight) * t,
      brandIconSize: brandIconSize + (other.brandIconSize - brandIconSize) * t,
      playbackButtonSize:
          playbackButtonSize +
          (other.playbackButtonSize - playbackButtonSize) * t,
      waveformHeight:
          waveformHeight + (other.waveformHeight - waveformHeight) * t,
      transcriptViewportHeight:
          transcriptViewportHeight +
          (other.transcriptViewportHeight - transcriptViewportHeight) * t,
      transcriptFocusScale:
          transcriptFocusScale +
          (other.transcriptFocusScale - transcriptFocusScale) * t,
      transcriptActionsBreakpoint:
          transcriptActionsBreakpoint +
          (other.transcriptActionsBreakpoint - transcriptActionsBreakpoint) * t,
      transcriptMotion: Duration(
        microseconds:
            (transcriptMotion.inMicroseconds +
                    (other.transcriptMotion.inMicroseconds -
                            transcriptMotion.inMicroseconds) *
                        t)
                .round(),
      ),
      audioLevelWidth:
          audioLevelWidth + (other.audioLevelWidth - audioLevelWidth) * t,
      dictationShortcutWidth:
          dictationShortcutWidth +
          (other.dictationShortcutWidth - dictationShortcutWidth) * t,
      recordingPanelBreakpoint:
          recordingPanelBreakpoint +
          (other.recordingPanelBreakpoint - recordingPanelBreakpoint) * t,
      playbackVolumeScale:
          playbackVolumeScale +
          (other.playbackVolumeScale - playbackVolumeScale) * t,
      motion: Duration(
        microseconds:
            (motion.inMicroseconds +
                    (other.motion.inMicroseconds - motion.inMicroseconds) * t)
                .round(),
      ),
    );
  }
}
