import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/data/models/dictation_settings.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/features/settings/settings_controller.dart';

class DictationSettingsCard extends StatelessWidget {
  const DictationSettingsCard({
    super.key,
    required this.settings,
    required this.controller,
  });
  final DictationSettings settings;
  final SettingsController controller;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final ThemeData theme = Theme.of(context);
    return VelesPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Голосовой ввод',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              Switch(
                value: settings.enabled,
                onChanged: controller.busy
                    ? null
                    : (bool value) => unawaited(controller.setEnabled(value)),
              ),
            ],
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            'Нажмите сочетание клавиш, диктуйте, затем нажмите ещё раз, чтобы остановиться.',
            style: theme.textTheme.bodyMedium,
          ),
          SizedBox(height: metrics.sectionGap),
          Text('Сочетание клавиш', style: theme.textTheme.labelLarge),
          SizedBox(height: metrics.itemGap),
          Wrap(
            spacing: metrics.itemGap,
            runSpacing: metrics.itemGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: metrics.dictationShortcutWidth,
                height: metrics.controlHeight,
                child: defaultTargetPlatform == TargetPlatform.macOS
                    ? const AppKitView(
                        viewType: 'io.github.velesui/dictation-shortcut',
                      )
                    : Center(child: Text(settings.shortcut)),
              ),
              VelesButton(
                label: 'Сбросить',
                variant: VelesButtonVariant.secondary,
                onPressed: controller.busy
                    ? null
                    : () => unawaited(controller.resetShortcut()),
              ),
            ],
          ),
          SizedBox(height: metrics.itemGap),
          Text(
            !settings.enabled
                ? 'Выключен. Настройки сочетания сохранены.'
                : !settings.registered
                ? 'Сочетание недоступно. Назначьте другое.'
                : 'Включён · ${settings.shortcut}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (settings.enabled &&
              (!settings.inputGranted || !settings.microphoneGranted)) ...[
            SizedBox(height: metrics.sectionGap),
            Text(
              'Разрешите доступ в настройках macOS:',
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: metrics.itemGap),
            Wrap(
              spacing: metrics.itemGap,
              runSpacing: metrics.itemGap,
              children: [
                if (!settings.inputGranted)
                  VelesButton(
                    label: 'Разрешить ввод',
                    variant: VelesButtonVariant.secondary,
                    onPressed: controller.busy
                        ? null
                        : () => unawaited(controller.requestInput()),
                  ),
                if (!settings.microphoneGranted)
                  VelesButton(
                    label: 'Разрешить микрофон',
                    variant: VelesButtonVariant.secondary,
                    onPressed: controller.busy
                        ? null
                        : () => unawaited(controller.requestMicrophone()),
                  ),
              ],
            ),
          ],
          SizedBox(height: metrics.sectionGap),
          Text(
            'Распознавание работает на вашем Mac. Текст печатается фразами в активное поле.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
