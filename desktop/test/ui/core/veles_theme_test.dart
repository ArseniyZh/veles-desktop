import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/components/veles_status_indicator.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';
import 'package:veles_desktop/ui/core/theme/veles_theme.dart';

void main() {
  testWidgets('Наведение не показывает всплывающие подсказки', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const VelesApp(
        home: Center(
          child: Tooltip(
            message: 'Всплывающая подсказка',
            waitDuration: Duration(milliseconds: 100),
            child: Text('Элемент'),
          ),
        ),
      ),
    );
    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Элемент')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Всплывающая подсказка'), findsNothing);
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });
  testWidgets('Системная светлая тема не меняет тёмное оформление', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    Brightness? actual;
    Color? background;
    await tester.pumpWidget(
      VelesApp(
        home: Builder(
          builder: (BuildContext context) {
            actual = Theme.of(context).brightness;
            background = Theme.of(context).scaffoldBackgroundColor;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(actual, Brightness.dark);
    expect(background, const Color(0xFF121214));
  });

  testWidgets(
    'Замена темы меняет поверхность, кнопку и статус без замены компонентов',
    (WidgetTester tester) async {
      final ThemeData original = VelesTheme.dark();
      const Color customSurface = Color(0xFF202840);
      const Color customPrimary = Color(0xFFFFDD88);
      const Color customSuccess = Color(0xFF88DDFF);
      final ThemeData replacement = VelesTheme.create(
        colors: original.colorScheme.copyWith(
          surfaceContainerLow: customSurface,
          primary: customPrimary,
        ),
        statusColors: original.extension<VelesStatusColors>()!.copyWith(
          success: customSuccess,
        ),
        metrics: const VelesMetrics(controlHeight: 60),
      );
      await tester.pumpWidget(
        VelesApp(
          theme: replacement,
          home: VelesPanel(
            child: Column(
              children: [
                VelesButton(label: 'Действие', onPressed: () {}),
                const VelesStatusIndicator(
                  label: 'Готово',
                  tone: VelesStatusTone.success,
                ),
              ],
            ),
          ),
        ),
      );
      final DecoratedBox panel = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(VelesPanel),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        panel.decoration,
        isA<BoxDecoration>().having(
          (BoxDecoration decoration) => decoration.color,
          'color',
          customSurface,
        ),
      );
      final Material button = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(FilledButton),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(button.color, customPrimary);
      expect(
        tester.getSize(find.byType(FilledButton)).height,
        greaterThanOrEqualTo(60),
      );
      final Icon status = tester.widget<Icon>(
        find.descendant(
          of: find.byType(VelesStatusIndicator),
          matching: find.byType(Icon),
        ),
      );
      expect(status.color, customSuccess);
    },
  );

  test('Текст и важные состояния имеют читаемый контраст на поверхностях', () {
    final ThemeData theme = VelesTheme.dark();
    final ColorScheme colors = theme.colorScheme;
    final VelesStatusColors statuses = theme.extension<VelesStatusColors>()!;
    for (final Color background in [
      colors.surface,
      colors.surfaceContainerLow,
    ]) {
      for (final Color foreground in [
        colors.onSurface,
        colors.onSurfaceVariant,
        colors.error,
        statuses.success,
        statuses.warning,
        statuses.info,
      ]) {
        final double first = foreground.computeLuminance();
        final double second = background.computeLuminance();
        final double ratio = first > second
            ? (first + 0.05) / (second + 0.05)
            : (second + 0.05) / (first + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5));
      }
    }
  });
}
