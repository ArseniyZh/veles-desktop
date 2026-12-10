import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/components/veles_panel.dart';
import 'package:veles_desktop/ui/core/components/veles_text_field.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';
import 'package:veles_desktop/ui/core/theme/veles_theme.dart';

void main() {
  for (final VelesButtonVariant variant in VelesButtonVariant.values) {
    testWidgets(
      'Короткая кнопка $variant занимает высоту компактного профиля',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          VelesApp(
            home: Center(
              child: VelesButton(
                label: 'Действие',
                variant: variant,
                onPressed: () {},
              ),
            ),
          ),
        );
        expect(tester.getSize(find.byType(VelesButton)).height, 36);
      },
    );
  }

  testWidgets('Смена палитры сохраняет размер кнопки и пиктограммы', (
    WidgetTester tester,
  ) async {
    final ThemeData dark = VelesTheme.dark();
    final ThemeData alternative = VelesTheme.create(
      colors: dark.colorScheme.copyWith(primary: const Color(0xFFFFDD88)),
      statusColors: dark.extension<VelesStatusColors>()!,
    );
    for (final ThemeData theme in [dark, alternative]) {
      await tester.pumpWidget(
        VelesApp(
          theme: theme,
          home: Center(
            child: VelesIconButton(
              icon: Icons.mic_none,
              label: 'Записать',
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(VelesIconButton)), const Size(36, 36));
      expect(tester.getSize(find.byIcon(Icons.mic_none)), const Size(16, 16));
    }
  });

  testWidgets('Однострочное поле сохраняет компактную высоту', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const VelesApp(
        home: Center(
          child: SizedBox(width: 240, child: VelesTextField(label: 'Название')),
        ),
      ),
    );
    expect(tester.getSize(find.byType(VelesTextField)).height, 36);
  });

  testWidgets('Поля панели настраиваются независимо от интервалов секций', (
    WidgetTester tester,
  ) async {
    final ThemeData dark = VelesTheme.dark();
    final VelesMetrics metrics = dark.extension<VelesMetrics>()!.copyWith(
      panelPadding: 20,
    );
    await tester.pumpWidget(
      VelesApp(
        theme: VelesTheme.create(
          colors: dark.colorScheme,
          statusColors: dark.extension<VelesStatusColors>()!,
          metrics: metrics,
        ),
        home: const Center(
          child: VelesPanel(child: SizedBox(width: 40, height: 20)),
        ),
      ),
    );
    expect(tester.getSize(find.byType(VelesPanel)), const Size(80, 60));
    expect(metrics.itemGap, 8);
    expect(metrics.sectionGap, 16);
    expect(metrics.pagePadding, 16);
  });

  testWidgets(
    'Высота области ввода настраивается и при наличии подписи снизу',
    (WidgetTester tester) async {
      final ThemeData dark = VelesTheme.dark();
      final ThemeData theme = VelesTheme.create(
        colors: dark.colorScheme,
        statusColors: dark.extension<VelesStatusColors>()!,
        metrics: const VelesMetrics(controlHeight: 60),
      );
      for (final VelesTextField field in const [
        VelesTextField(label: 'Название'),
        VelesTextField(label: 'С пояснением', helperText: 'Введите название'),
        VelesTextField(label: 'С ошибкой', errorText: 'Название не задано'),
      ]) {
        for (final double scale in [0.75, 1.0, 2.0]) {
          await tester.pumpWidget(
            VelesApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Center(child: SizedBox(width: 240, child: field)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final Size? inputSize = InputDecorator.containerOf(
            tester.element(find.byType(EditableText)),
          )?.size;
          expect(
            inputSize?.height,
            greaterThanOrEqualTo(60),
            reason: '${field.label}, масштаб $scale',
          );
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  test(
    'Частичная типографика сохраняет остальные роли компактного профиля',
    () {
      final ThemeData dark = VelesTheme.dark();
      final ThemeData alternative = VelesTheme.create(
        colors: dark.colorScheme,
        statusColors: dark.extension<VelesStatusColors>()!,
        typography: const TextTheme(bodyLarge: TextStyle(fontSize: 18)),
      );
      expect(alternative.textTheme.bodyLarge?.fontSize, 18);
      expect(alternative.textTheme.titleLarge, dark.textTheme.titleLarge);
      expect(alternative.textTheme.bodyMedium, dark.textTheme.bodyMedium);
    },
  );

  for (final VelesTextField field in const [
    VelesTextField(label: 'С пояснением', helperText: 'Введите название'),
    VelesTextField(label: 'С ошибкой', errorText: 'Название не задано'),
  ]) {
    testWidgets('Поле «${field.label}» сохраняет высоту области ввода', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        VelesApp(
          home: Center(child: SizedBox(width: 240, child: field)),
        ),
      );
      final Size? inputSize = InputDecorator.containerOf(
        tester.element(find.byType(EditableText)),
      )?.size;
      expect(inputSize?.height, 36);
      expect(
        tester.getSize(find.byType(VelesTextField)).height,
        greaterThan(36),
      );
    });
  }

  testWidgets(
    'Длинная подпись при увеличении текста расширяет кнопку по высоте',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: Center(
              child: SizedBox(
                width: 180,
                child: VelesButton(
                  label: 'Подготовить сообщение по итогам встречи',
                  isLoading: true,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(VelesButton)).height, greaterThan(36));
      expect(
        find.text('Подготовить сообщение по итогам встречи'),
        findsOneWidget,
      );
    },
  );

  test('Интерполяция сохраняет самостоятельные роли метрик', () {
    const VelesMetrics compact = VelesMetrics();
    final VelesMetrics spacious = compact.copyWith(
      controlPaddingHorizontal: 20,
      controlPaddingVertical: 12,
      statusDotSize: 10,
      panelPadding: 20,
      itemGap: 12,
      sectionGap: 24,
      pagePadding: 24,
    );
    final VelesMetrics middle = compact.lerp(spacious, 0.5);
    expect(middle.controlPaddingHorizontal, 16);
    expect(middle.controlPaddingVertical, 10);
    expect(middle.statusDotSize, 8);
    expect(middle.panelPadding, 16);
    expect(middle.itemGap, 10);
    expect(middle.sectionGap, 20);
    expect(middle.pagePadding, 20);
    expect(middle.controlHeight, compact.controlHeight);
  });
}
