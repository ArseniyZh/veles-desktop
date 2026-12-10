import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/core/components/veles_button.dart';
import 'package:veles_desktop/ui/core/components/veles_icon_button.dart';
import 'package:veles_desktop/ui/core/components/veles_text_field.dart';
import 'package:veles_desktop/ui/core/theme/veles_theme.dart';

void main() {
  for (final bool disableAnimations in [false, true]) {
    testWidgets(
      'Индикатор сохраняет цвет темы при disableAnimations=$disableAnimations',
      (WidgetTester tester) async {
        final ThemeData theme = VelesTheme.dark();
        await tester.pumpWidget(
          VelesApp(
            theme: theme,
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: disableAnimations),
              child: const VelesActivityIndicator(),
            ),
          ),
        );
        expect(
          _activityIndicatorColor(tester),
          theme.progressIndicatorTheme.color,
        );
      },
    );

    testWidgets(
      'Прогресс кнопки использует цвет недоступности при disableAnimations=$disableAnimations',
      (WidgetTester tester) async {
        final ThemeData theme = VelesTheme.dark();
        await tester.pumpWidget(
          VelesApp(
            theme: theme,
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: disableAnimations),
              child: VelesIconButton(
                icon: Icons.mic_none,
                label: 'Записать',
                isLoading: true,
                onPressed: () {},
              ),
            ),
          ),
        );
        expect(
          _activityIndicatorColor(tester),
          theme.colorScheme.onSurfaceVariant,
        );
      },
    );
  }

  for (final VelesButtonVariant variant in VelesButtonVariant.values) {
    testWidgets('Кнопка $variant передаёт нажатие', (
      WidgetTester tester,
    ) async {
      int calls = 0;
      await tester.pumpWidget(
        VelesApp(
          home: VelesButton(
            label: 'Действие',
            variant: variant,
            onPressed: () => calls += 1,
          ),
        ),
      );
      await tester.tap(find.text('Действие'));
      expect(calls, 1);
    });
  }

  testWidgets('Недоступная кнопка сообщает о недоступности', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        const VelesApp(home: VelesButton(label: 'Недоступно', onPressed: null)),
      );
      expect(
        tester
            .getSemantics(find.byType(FilledButton))
            .flagsCollection
            .isEnabled,
        Tristate.isFalse,
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('Выполнение блокирует повторные нажатия и сохраняет подпись', (
    WidgetTester tester,
  ) async {
    int calls = 0;
    await tester.pumpWidget(
      VelesApp(
        home: VelesButton(
          label: 'Выполнить',
          isLoading: true,
          onPressed: () => calls += 1,
        ),
      ),
    );
    await tester.tap(find.text('Выполнить'));
    expect(calls, 0);
    expect(find.text('Выполнить'), findsOneWidget);
  });

  testWidgets('Кнопка с иконкой имеет подпись и передаёт нажатие', (
    WidgetTester tester,
  ) async {
    int calls = 0;
    await tester.pumpWidget(
      VelesApp(
        home: VelesIconButton(
          icon: Icons.mic_none,
          label: 'Записать',
          onPressed: () => calls += 1,
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Записать'));
    expect(calls, 1);
  });

  testWidgets('Выполняющаяся кнопка с иконкой блокирует нажатия', (
    WidgetTester tester,
  ) async {
    int calls = 0;
    await tester.pumpWidget(
      VelesApp(
        home: VelesIconButton(
          icon: Icons.mic_none,
          label: 'Записать',
          isLoading: true,
          onPressed: () => calls += 1,
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Записать'));
    expect(calls, 0);
  });

  testWidgets('Поле передаёт русский текст и сохраняет подпись', (
    WidgetTester tester,
  ) async {
    String value = '';
    await tester.pumpWidget(
      VelesApp(
        home: VelesTextField(
          label: 'Поручение',
          onChanged: (String text) => value = text,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Открой приложение');
    expect(value, 'Открой приложение');
    expect(find.text('Поручение'), findsOneWidget);
  });

  testWidgets('Ошибка поля видна текстом', (WidgetTester tester) async {
    await tester.pumpWidget(
      const VelesApp(
        home: VelesTextField(
          label: 'Поручение',
          errorText: 'Введите поручение',
        ),
      ),
    );
    expect(find.text('Введите поручение'), findsOneWidget);
  });

  testWidgets('Недоступное поле не активирует ввод', (
    WidgetTester tester,
  ) async {
    final TextEditingController controller = TextEditingController(
      text: 'Сохранённый текст',
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      VelesApp(
        home: VelesTextField(
          label: 'Поручение',
          controller: controller,
          enabled: false,
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    expect(tester.testTextInput.isVisible, isFalse);
    expect(controller.text, 'Сохранённый текст');
  });

  testWidgets('Уменьшение анимации заменяет вращение статичным индикатором', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const VelesApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: VelesActivityIndicator(),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byIcon(Icons.hourglass_top), findsOneWidget);
  });
}

Color? _activityIndicatorColor(WidgetTester tester) {
  final BuildContext context = tester.element(
    find.byType(VelesActivityIndicator),
  );
  if (MediaQuery.disableAnimationsOf(context)) {
    final Finder icon = find.byIcon(Icons.hourglass_top);
    return tester.widget<Icon>(icon).color ??
        IconTheme.of(tester.element(icon)).color;
  }
  return tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .color ??
      Theme.of(context).progressIndicatorTheme.color;
}
