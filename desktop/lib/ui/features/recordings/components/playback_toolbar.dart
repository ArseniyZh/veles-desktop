import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSlider;
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/playback_snapshot.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';

class PlaybackToolbar extends StatelessWidget {
  const PlaybackToolbar({required this.controller, super.key});
  static const int _skipIntervalMs = 10000;
  final PlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    String speedLabel(double speed) =>
        '${speed.toStringAsFixed(speed % 1 == 0 ? 0 : 1)}×';
    final TextStyle? speedStyle = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurface);
    final TextPainter measure = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    double speedLabelWidth = 0;
    for (final double speed in PlaybackSnapshot.speeds) {
      measure.text = TextSpan(text: speedLabel(speed), style: speedStyle);
      measure.layout();
      if (measure.width > speedLabelWidth) {
        speedLabelWidth = measure.width;
      }
    }
    measure.dispose();
    final double menuWidth =
        speedLabelWidth +
        metrics.controlPaddingHorizontal * 2 +
        metrics.iconSize;
    final bool enabled =
        !controller.blocked &&
        !controller.preparing &&
        controller.snapshot.phase != PlaybackPhase.failed;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: metrics.sectionGap,
      runSpacing: metrics.itemGap,
      children: [
        Semantics(
          container: true,
          label: 'Скорость воспроизведения',
          child: DropdownButton<double>(
            value: controller.speed,
            isDense: true,
            itemHeight: null,
            menuWidth: menuWidth,
            underline: const SizedBox.shrink(),
            iconSize: metrics.iconSize,
            iconEnabledColor: Theme.of(context).colorScheme.onSurface,
            style: speedStyle,
            borderRadius: BorderRadius.circular(metrics.radius),
            // Постоянная ширина и правое выравнивание сохраняют стрелку на месте.
            selectedItemBuilder: (BuildContext context) =>
                List<Widget>.generate(
                  PlaybackSnapshot.speeds.length,
                  (int _) => SizedBox(
                    width: speedLabelWidth,
                    child: Text(
                      speedLabel(controller.speed),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ),
            items: [
              for (final double speed in PlaybackSnapshot.speeds)
                DropdownMenuItem<double>(
                  value: speed,
                  child: Text(speedLabel(speed)),
                ),
            ],
            onChanged: enabled
                ? (double? value) {
                    if (value != null) {
                      unawaited(controller.setSpeed(value));
                    }
                  }
                : null,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            VelesIconButton(
              icon: Icons.replay_10_rounded,
              label: 'Назад на 10 секунд',
              variant: VelesIconButtonVariant.plain,
              onPressed: enabled
                  ? () => controller.skip(-_skipIntervalMs)
                  : null,
            ),
            SizedBox(width: metrics.itemGap),
            VelesIconButton(
              icon: controller.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              label: controller.playing ? 'Пауза' : 'Воспроизвести',
              isLoading: controller.preparing,
              variant: VelesIconButtonVariant.primary,
              onPressed: controller.blocked ? null : controller.toggle,
            ),
            SizedBox(width: metrics.itemGap),
            VelesIconButton(
              icon: Icons.forward_10_rounded,
              label: 'Вперёд на 10 секунд',
              variant: VelesIconButtonVariant.plain,
              onPressed: enabled
                  ? () => controller.skip(_skipIntervalMs)
                  : null,
            ),
          ],
        ),
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Громкость воспроизведения',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                controller.volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                size: metrics.iconSize,
                color: Theme.of(context).colorScheme.onSurface,
              ),
              SizedBox(width: metrics.itemGap / 2),
              Align(
                widthFactor: metrics.playbackVolumeScale,
                heightFactor: 1,
                // CupertinoSlider не использует OverlayPortal, который ломает
                // дерево доступности macOS при прокрутке (Flutter #190357).
                child: Transform.scale(
                  scale: metrics.playbackVolumeScale,
                  child: SizedBox(
                    width: metrics.playbackVolumeWidth,
                    child: CupertinoSlider(
                      value: controller.volume,
                      activeColor: Theme.of(context).colorScheme.onSurface,
                      thumbColor: Theme.of(context).colorScheme.onSurface,
                      onChanged: enabled
                          ? (double value) =>
                                unawaited(controller.setVolume(value))
                          : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
