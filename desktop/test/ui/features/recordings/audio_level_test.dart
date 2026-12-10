import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/ui/core/theme/veles_theme.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_level.dart';

void main() {
  testWidgets(
    'Quiet input lights multiple segments and silence settles without fake activity',
    (WidgetTester tester) async {
      Future<void> show(double value, {bool reducedMotion = false}) =>
          tester.pumpWidget(
            VelesApp(
              home: Builder(
                builder: (BuildContext context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: reducedMotion),
                  child: AudioLevel(
                    label: 'Микрофон',
                    value: value,
                    icon: Icons.mic_none,
                  ),
                ),
              ),
            ),
          );
      int activeSegments() => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(AudioLevel),
              matching: find.byType(DecoratedBox),
            ),
          )
          .where(
            (DecoratedBox box) =>
                (box.decoration as BoxDecoration).color !=
                VelesTheme.dark().colorScheme.surfaceContainerHigh,
          )
          .length;

      await show(0);
      expect(activeSegments(), 0);
      await show(0.01);
      await tester.pumpAndSettle();
      expect(activeSegments(), greaterThan(3));
      await show(0);
      await tester.pump(const Duration(milliseconds: 50));
      expect(activeSegments(), greaterThan(0));
      await tester.pumpAndSettle();
      expect(activeSegments(), 0);
      await tester.pump(const Duration(seconds: 1));
      expect(activeSegments(), 0);

      await show(0.1, reducedMotion: true);
      await tester.pump();
      expect(activeSegments(), greaterThan(8));
      await show(0, reducedMotion: true);
      await tester.pump();
      expect(activeSegments(), 0);
      expect(tester.takeException(), isNull);
    },
  );
}
