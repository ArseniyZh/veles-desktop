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
    final bool enabled =
        !controller.blocked &&
        !controller.preparing &&
        controller.snapshot.phase != PlaybackPhase.failed;
    return Wrap(
      alignment: WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: metrics.sectionGap,
      runSpacing: metrics.itemGap,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            VelesIconButton(
              icon: Icons.replay_10_rounded,
              label: 'Назад на 10 секунд',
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
              onPressed: controller.blocked ? null : controller.toggle,
            ),
            SizedBox(width: metrics.itemGap),
            VelesIconButton(
              icon: Icons.forward_10_rounded,
              label: 'Вперёд на 10 секунд',
              onPressed: enabled
                  ? () => controller.skip(_skipIntervalMs)
                  : null,
            ),
            SizedBox(width: metrics.itemGap),
            Semantics(
              container: true,
              label: 'Скорость воспроизведения',
              child: DropdownButton<double>(
                value: controller.speed,
                isDense: true,
                itemHeight: null,
                underline: const SizedBox.shrink(),
                iconSize: metrics.iconSize,
                iconEnabledColor: Theme.of(context).colorScheme.onSurface,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurface),
                borderRadius: BorderRadius.circular(metrics.radius),
                items: [
                  for (final double speed in PlaybackSnapshot.speeds)
                    DropdownMenuItem<double>(
                      value: speed,
                      child: Text(
                        '${speed.toStringAsFixed(speed % 1 == 0 ? 0 : 1)}×',
                      ),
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
              SizedBox(width: metrics.itemGap),
              SizedBox(
                width: metrics.playbackVolumeWidth,
                // CupertinoSlider не использует OverlayPortal, который ломает
                // дерево доступности macOS при прокрутке (Flutter #190357).
                child: CupertinoSlider(
                  value: controller.volume,
                  activeColor: Theme.of(context).colorScheme.onSurface,
                  thumbColor: Theme.of(context).colorScheme.onSurface,
                  onChanged: enabled
                      ? (double value) => unawaited(controller.setVolume(value))
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
