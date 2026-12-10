import 'package:flutter_test/flutter_test.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSlider;
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/ui/features/recordings/components/audio_time.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_controls.dart';
import 'package:veles_desktop/ui/features/recordings/components/waveform_seek_bar.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';

import '../../../support/fake_playback.dart';

void main() {
  for (final double scale in [1.0, 2.0]) {
    testWidgets('Inline player fits a compact window at text scale $scale', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(420, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final AudioRecording item = AudioRecording(
        id: 'a',
        createdAt: DateTime.utc(2026),
        durationMs: 120000,
        status: RecordingStatus.interrupted,
        microphoneName: 'Mic',
        warning: 'Запись была прервана.',
      );
      final PlaybackController playback = PlaybackController(
        audioPath: (_) => '/audio.m4a',
        native: FakePlayback(),
      );
      final WaveformController waveform = WaveformController(
        audioPath: (_) => '/audio.m4a',
      );
      addTearDown(playback.dispose);
      addTearDown(waveform.dispose);
      await playback.select(item);
      await tester.pumpWidget(
        VelesApp(
          home: Builder(
            builder: (BuildContext context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    RecordingControls(
                      snapshot: const RecordingSnapshot(
                        phase: CapturePhase.recording,
                        elapsedMs: 125000,
                      ),
                      onToggle: () {},
                    ),
                    RecordingCard(
                      recording: item,
                      playback: playback,
                      waveform: waveform,
                      onSelect: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -1200),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Воспроизвести'), findsOneWidget);
    });
  }
  testWidgets(
    'Dragging the waveform commits once without selecting the card again',
    (WidgetTester tester) async {
      final FakePlayback native = FakePlayback();
      final PlaybackController playback = PlaybackController(
        audioPath: (_) => '/audio.m4a',
        native: native,
      );
      final WaveformController waveform = WaveformController(
        audioPath: (_) => '/audio.m4a',
      );
      addTearDown(playback.dispose);
      addTearDown(waveform.dispose);
      final AudioRecording item = AudioRecording(
        id: 'a',
        createdAt: DateTime.utc(2026),
        durationMs: 120000,
        status: RecordingStatus.ready,
        microphoneName: 'Mic',
      );
      await playback.select(item);
      int selections = 0;
      await tester.pumpWidget(
        VelesApp(
          home: RecordingCard(
            recording: item,
            playback: playback,
            waveform: waveform,
            onSelect: () {
              selections++;
            },
          ),
        ),
      );
      final Finder gesture = find.descendant(
        of: find.byType(WaveformSeekBar),
        matching: find.byType(GestureDetector),
      );
      final Rect rect = tester.getRect(gesture);
      final TestGesture pointer = await tester.startGesture(
        Offset(rect.left + 5, rect.center.dy),
      );
      await pointer.moveTo(
        Offset(rect.left + rect.width * 0.3, rect.center.dy),
      );
      await tester.pump();
      await pointer.moveTo(
        Offset(rect.left + rect.width * 0.7, rect.center.dy),
      );
      await tester.pump();
      expect(playback.positionMs, closeTo(84000, 10));
      expect(native.seeks, isEmpty);
      await pointer.up();
      await playback.endScrub();
      await tester.pump();
      expect(native.seeks, [84000]);
      expect(selections, 0);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(DropdownButton<double>));
      await tester.pumpAndSettle();
      for (final String speed in ['0.5×', '1×', '1.5×', '2×']) {
        expect(find.text(speed), findsWidgets);
      }
      await tester.tap(find.text('1.5×').last);
      await tester.pumpAndSettle();
      expect(playback.speed, 1.5);
      expect(native.value.speed, 1.5);
      final Rect volume = tester.getRect(find.byType(CupertinoSlider));
      await tester.dragFrom(
        Offset(volume.right - 14, volume.center.dy),
        Offset(-volume.width / 2, 0),
      );
      await tester.pumpAndSettle();
      expect(playback.volume, inExclusiveRange(0, 1));
      expect(native.value.volume, playback.volume);
      expect(selections, 0);
      expect(tester.takeException(), isNull);
    },
  );

  test('Audio time supports recordings longer than an hour', () {
    expect(audioTime(3_665_000), '1:01:05');
  });

  test('rejects unknown capture phases and non-finite levels', () {
    final Map<String, Object?> state = {
      'phase': 'idle',
      'elapsedMs': 0,
      'systemLevel': 0,
      'microphoneLevel': 0,
    };
    expect(
      () => RecordingSnapshot.decode({...state, 'phase': 'unknown'}),
      throwsFormatException,
    );
    expect(
      () => RecordingSnapshot.decode({...state, 'systemLevel': double.nan}),
      throwsFormatException,
    );
  });
}
