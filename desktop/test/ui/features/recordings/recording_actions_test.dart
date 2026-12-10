import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/rename_recording_dialog.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';

import '../../../support/fake_playback.dart';

void main() {
  final AudioRecording item = AudioRecording(
    id: 'a2222222-2222-4222-8222-222222222222',
    createdAt: DateTime.utc(2026, 12, 10),
    durationMs: 2000,
    status: RecordingStatus.ready,
    microphoneName: 'Mic',
  );

  testWidgets(
    'menu rename, cancellation and delete confirmation do not toggle the player',
    (tester) async {
      final PlaybackController playback = PlaybackController(
        audioPath: (_) => '/audio.wav',
        native: FakePlayback(),
      );
      final WaveformController waveform = WaveformController(
        audioPath: (_) => '/audio.wav',
      );
      addTearDown(playback.dispose);
      addTearDown(waveform.dispose);
      final List<String> names = [];
      int deletions = 0;
      int selections = 0;
      await tester.pumpWidget(
        VelesApp(
          home: RecordingCard(
            recording: item,
            playback: playback,
            waveform: waveform,
            onSelect: () => selections++,
            onRename: (String name) async => names.add(name),
            onDelete: () async {
              deletions++;
            },
          ),
        ),
      );
      expect(find.text('Без названия'), findsOneWidget);
      final Finder icon = find.byIcon(Icons.more_horiz);
      final Finder button = find.ancestor(
        of: icon,
        matching: find.byType(IconButton),
      );
      final ColorScheme colors = Theme.of(tester.element(icon)).colorScheme;
      final VelesMetrics metrics = VelesMetrics.of(tester.element(icon));
      Color? background() => tester
          .widget<Material>(
            find.descendant(of: button, matching: find.byType(Material)).first,
          )
          .color;
      Color? foreground() => IconTheme.of(tester.element(icon)).color;
      expect(background(), Colors.transparent);
      expect(foreground(), colors.onSurfaceVariant);
      expect(
        tester.getSize(button).shortestSide,
        greaterThanOrEqualTo(metrics.controlHeight),
      );
      expect(
        tester.getTopLeft(button).dx -
            tester.getTopRight(find.text('00:02')).dx,
        greaterThanOrEqualTo(metrics.itemGap),
      );
      final TestGesture mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(button));
      await tester.pumpAndSettle();
      expect(background(), colors.surfaceContainer);
      expect(foreground(), colors.onSurface);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(background(), Colors.transparent);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(background(), colors.surfaceContainer);
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(background(), Colors.transparent);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Переименовать…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '../outside');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Сохранить'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(names, isEmpty);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Переименовать…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Встреча команды');
      await tester.pump();
      expect(find.text('Файл: Встреча команды.wav'), findsOneWidget);
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(names, ['Встреча команды']);
      for (final bool confirm in [false, true]) {
        await tester.tap(icon);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Удалить…'));
        await tester.pumpAndSettle();
        expect(find.text('Удалить запись?'), findsOneWidget);
        await tester.tap(find.text(confirm ? 'Удалить' : 'Отмена'));
        await tester.pumpAndSettle();
        expect(deletions, confirm ? 1 : 0);
      }
      expect(selections, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('rename dialog fits a compact window with doubled text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      VelesApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: RenameRecordingDialog(recording: item),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'a/b');
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
