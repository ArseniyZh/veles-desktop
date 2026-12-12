import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/dictation_settings.dart';
import 'package:veles_desktop/data/services/recording/dictation_native.dart';
import 'package:veles_desktop/ui/features/settings/settings_controller.dart';
import 'package:veles_desktop/ui/features/settings/settings_page.dart';

const DictationSettings disabled = DictationSettings(
  enabled: false,
  shortcut: '⌘⇧Space',
  registered: false,
  inputGranted: false,
  microphoneGranted: false,
);
const DictationSettings enabled = DictationSettings(
  enabled: true,
  shortcut: '⌘⇧Space',
  registered: true,
  inputGranted: false,
  microphoneGranted: false,
);

class FakeDictation extends DictationNative {
  DictationSettings value = disabled;
  Completer<DictationSettings>? readGate;
  bool fail = false;
  @override
  Future<DictationSettings> read() async => readGate?.future ?? value;
  @override
  Future<DictationSettings> setEnabled(bool next) async {
    if (fail) {
      throw PlatformException(
        code: 'internal',
        message: 'Traceback private details',
      );
    }
    value = next ? enabled : disabled;
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('settings contract rejects malformed types', () {
    expect(
      () => DictationSettings.decode({'enabled': 'true'}),
      throwsFormatException,
    );
    expect(
      DictationSettings.decode({
        'enabled': false,
        'shortcut': '⌘⇧Space',
        'registered': false,
        'inputGranted': true,
        'microphoneGranted': false,
      }).inputGranted,
      isTrue,
    );
  });

  test('a late poll does not overwrite the enabled setting', () async {
    final FakeDictation native = FakeDictation()
      ..readGate = Completer<DictationSettings>();
    final SettingsController controller = SettingsController(native: native);
    addTearDown(controller.dispose);
    final Future<void> reading = controller.refresh();
    await controller.setEnabled(true);
    native.readGate!.complete(disabled);
    await reading;
    expect(controller.settings, enabled);
  });

  test(
    'failed changes preserve state and hide technical error details',
    () async {
      final FakeDictation native = FakeDictation();
      final SettingsController controller = SettingsController(native: native);
      addTearDown(controller.dispose);
      await controller.refresh();
      native.fail = true;
      final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
      final List<FlutterErrorDetails> errors = [];
      FlutterError.onError = errors.add;
      try {
        await controller.setEnabled(true);
      } finally {
        FlutterError.onError = previous;
      }
      expect(controller.settings, disabled);
      expect(controller.error, isNot(contains('Traceback')));
      expect(errors.single.exception, isA<PlatformException>());
      await controller.refresh();
      expect(controller.error, isNull);
    },
  );

  testWidgets(
    'settings stay in the page and expose enablement and permissions',
    (WidgetTester tester) async {
      final SettingsController controller = SettingsController(
        native: FakeDictation(),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        VelesApp(home: SettingsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Настройки'), findsOneWidget);
      expect(find.text('Голосовой ввод'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(find.text('Разрешить ввод'), findsOneWidget);
      expect(find.text('Разрешить микрофон'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switch thumb keeps its color on hover', (
    WidgetTester tester,
  ) async {
    final SettingsController controller = SettingsController(
      native: FakeDictation(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      VelesApp(home: SettingsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    final BuildContext context = tester.element(find.byType(Switch));
    final WidgetStateProperty<Color?> thumb = Theme.of(context)
        .switchTheme
        .thumbColor!;
    for (final bool selected in [false, true]) {
      for (final bool disabled in [false, true]) {
        final Set<WidgetState> states = {
          if (selected) WidgetState.selected,
          if (disabled) WidgetState.disabled,
        };
        expect(
          thumb.resolve({...states, WidgetState.hovered}),
          thumb.resolve(states),
        );
      }
    }
  });

  testWidgets('settings fit a narrow window with enlarged text', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 550));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final SettingsController controller = SettingsController(
      native: FakeDictation()..value = enabled,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      VelesApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: SettingsPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
