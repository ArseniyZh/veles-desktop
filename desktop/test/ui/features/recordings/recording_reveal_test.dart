import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_card.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_feed.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recordings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LocalDataStore store;
  late RecordingController controller;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('veles-recording-reveal-');
    store = await LocalDataStore.open(
      paths: DataPaths(root),
      appVersion: 'test',
    );
    controller = RecordingController(_Repository(store));
    controller.recordings = List.generate(
      30,
      (int index) => AudioRecording(
        id: 'item-$index',
        createdAt: DateTime(2026, 12, 11).subtract(Duration(minutes: index)),
        durationMs: 120000,
        status: RecordingStatus.ready,
        microphoneName: 'Mic',
        audioFileName: 'Запись $index.wav',
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, (MethodCall call) async {
          return switch ((call.method, call.arguments)) {
            ('loadPlayback', {'id': final String id}) => {
              'recordingId': id,
              'phase': 'paused',
              'positionMs': 0,
              'durationMs': 120000,
              'revision': 1,
            },
            ('waveform', _) => {
              'durationMs': 120000,
              'intervalMs': 120000,
              'peaks': [0.5],
              'rms': [0.4],
            },
            _ => null,
          };
        });
  });
  tearDown(() async {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, null);
    await store.close();
    await root.delete(recursive: true);
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(840, 620),
    bool reducedMotion = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      VelesApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reducedMotion),
            child: RecordingsPage(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(int index) => find.byKey(ValueKey('recording:item-$index'));
  ScrollPosition outerPosition(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  for (final bool reducedMotion in [false, true]) {
    testWidgets(
      'expansion and text reveal their full card, reduced motion: $reducedMotion',
      (WidgetTester tester) async {
        await show(tester, reducedMotion: reducedMotion);
        await tester.tap(find.text('Запись 0'));
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(card(0)).dy, lessThanOrEqualTo(620));
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(card(0)).dy, lessThanOrEqualTo(620));
        expect(find.byType(TranscriptFeed).hitTestable(), findsOneWidget);

        final double position = outerPosition(tester).pixels;
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        expect(outerPosition(tester).pixels, position);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('a tall card is aligned to the top without shifting its text', (
    WidgetTester tester,
  ) async {
    await show(tester, size: const Size(840, 460));
    await tester.tap(find.text('Запись 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Слушать с текстом'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card(0)).dy, closeTo(16, 1));
    final ScrollPosition inner = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(TranscriptFeed),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    expect(inner.pixels, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a visible card stays put in a large window', (
    WidgetTester tester,
  ) async {
    await show(tester, size: const Size(1440, 1200));
    final double top = tester.getTopLeft(card(0)).dy;
    await tester.tap(find.text('Запись 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Слушать с текстом'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card(0)).dy, top);
    expect(outerPosition(tester).pixels, 0);
    expect(tester.getBottomLeft(card(0)).dy, lessThan(1200));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual page scrolling cancels a pending reveal', (
    WidgetTester tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Запись 0'));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position:
            tester.getTopLeft(find.byType(CustomScrollView)) +
            const Offset(4, 4),
        scrollDelta: const Offset(0, 60),
      ),
    );
    await tester.pump();
    final double position = outerPosition(tester).pixels;
    await tester.pumpAndSettle();
    expect(outerPosition(tester).pixels, position);
    expect(position, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rapid selection reveals only the latest expanded recording', (
    WidgetTester tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Запись 0'));
    await tester.pump();
    await tester.tap(find.text('Запись 1'));
    await tester.pumpAndSettle();
    expect(controller.playback.selected?.id, 'item-1');
    expect(tester.getTopLeft(card(1)).dy, greaterThanOrEqualTo(0));
    expect(tester.getBottomLeft(card(1)).dy, lessThanOrEqualTo(620));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the last recording reveals its text in a long lazy library', (
    WidgetTester tester,
  ) async {
    await show(tester);
    final ScrollPosition position = outerPosition(tester);
    await tester.scrollUntilVisible(
      find.text('Запись 29'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Запись 29'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Слушать с текстом'));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(card(29)).dy, lessThanOrEqualTo(620));
    expect(tester.getTopLeft(card(29)).dy, greaterThanOrEqualTo(0));
    expect(find.byType(RecordingCard).evaluate().length, lessThan(20));

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byType(TranscriptFeed)),
        scrollDelta: const Offset(0, 160),
      ),
    );
    await tester.pumpAndSettle();
    final double manuallyBrowsed = position.pixels;
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, manuallyBrowsed);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

class _Repository extends RecordingsRepository {
  _Repository(super.store);

  @override
  Future<RecordingTranscript?> transcript(AudioRecording item) async =>
      RecordingTranscript(
        recordingId: item.id,
        audioSha256: 'a' * 64,
        segments: List.generate(
          40,
          (int index) => TranscriptSegment(
            startSeconds: index * 2,
            endSeconds: index * 2 + 1,
            text: 'Текст реплики $index',
            timing: TranscriptTiming.chunk,
            attribution: const SpeakerAttribution(1),
          ),
        ),
      );
}
