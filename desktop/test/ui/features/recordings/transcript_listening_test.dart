import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/core/components/veles_activity_indicator.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_transcript_controls.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_action_button.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_cue.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_feed.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

import '../../../support/fake_playback.dart';

final AudioRecording item = AudioRecording(
  id: 'a',
  createdAt: DateTime.utc(2026),
  durationMs: 120000,
  status: RecordingStatus.ready,
  microphoneName: 'Mic',
);

RecordingTranscript transcript({
  int count = 40,
  bool longText = false,
}) => RecordingTranscript(
  recordingId: item.id,
  audioSha256: 'a'.padLeft(64, 'a'),
  segments: List.generate(
    count,
    (int index) => TranscriptSegment(
      startSeconds: index * 0.1,
      endSeconds: index * 0.1 + 0.08,
      text:
          'Реплика $index${longText ? ' — длинный текст с переносами строк. ' * 8 : ''}',
      timing: TranscriptTiming.chunk,
      attribution: SpeakerAttribution(index % 2 + 1),
    ),
  ),
);

void main() {
  late ValueNotifier<bool> following;
  late FakePlayback native;
  late PlaybackController playback;
  setUp(() async {
    following = ValueNotifier<bool>(true);
    native = FakePlayback();
    playback = PlaybackController(
      audioPath: (_) => '/audio.wav',
      native: native,
    );
    await playback.select(item);
  });
  tearDown(() {
    playback.dispose();
    following.dispose();
  });

  group('ready transcript gate', () {
    late Directory root;
    late LocalDataStore store;
    late _Repository repository;
    late TranscriptionController controller;
    setUp(() async {
      root = await Directory.systemTemp.createTemp(
        'veles-transcript-listening-',
      );
      store = await LocalDataStore.open(
        paths: DataPaths(root),
        appVersion: 'test',
      );
      repository = _Repository(store);
      controller = TranscriptionController(repository);
    });
    tearDown(() async {
      await controller.close();
      controller.dispose();
      await store.close();
      await root.delete(recursive: true);
    });
    Future<void> show(WidgetTester tester, {AudioRecording? recording}) =>
        tester.pumpWidget(
          VelesApp(
            home: SingleChildScrollView(
              child: RecordingTranscriptControls(
                recording: recording ?? item,
                transcription: controller,
                playback: playback,
              ),
            ),
          ),
        );
    testWidgets(
      'is hidden initially, warns without generating, opens saved text and hides without playing',
      (WidgetTester tester) async {
        await show(tester);
        expect(find.byType(TranscriptFeed), findsNothing);
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(find.textContaining('выберите любой формат'), findsOneWidget);
        expect(find.byType(TranscriptFeed), findsNothing);
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        repository.saved = transcript();
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsOneWidget);
        expect(native.plays, 0);
        expect(native.seeks, isEmpty);
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsNothing);
        expect(native.pauses, 0);
        expect(controller.activeId, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'manual browsing keeps the text height and places return beside transcript actions',
      (WidgetTester tester) async {
        repository.saved = transcript(count: 1000);
        await show(tester);
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        final Finder list = find.byKey(
          const ValueKey<String>('transcript-feed-list'),
        );
        final Finder controls = find.byType(RecordingTranscriptControls);
        final double originalHeight = tester.getSize(controls).height;
        final double listTop = tester.getTopLeft(list).dy;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(list),
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(controls).height, originalHeight);
        expect(tester.getTopLeft(list).dy, listTop);
        final Finder returning = find.text('К текущему моменту').hitTestable();
        expect(returning, findsOneWidget);
        expect(
          (tester.getCenter(returning).dy -
                  tester.getCenter(find.text('Скрыть текст')).dy)
              .abs(),
          lessThan(1),
        );
        expect(
          tester.getCenter(returning).dx,
          greaterThan(tester.getCenter(find.text('Скрыть текст')).dx),
        );
        await tester.tap(returning);
        await tester.pumpAndSettle();
        expect(find.text('К текущему моменту').hitTestable(), findsNothing);
        expect(tester.getSize(controls).height, originalHeight);
        expect(tester.getTopLeft(list).dy, listTop);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'a narrow enlarged toolbar keeps the same height when return appears',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        repository.saved = transcript(count: 1000);
        await tester.pumpWidget(
          VelesApp(
            home: Builder(
              builder: (BuildContext context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(2)),
                child: SingleChildScrollView(
                  child: RecordingTranscriptControls(
                    recording: item,
                    transcription: controller,
                    playback: playback,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        final Finder list = find.byKey(
          const ValueKey<String>('transcript-feed-list'),
        );
        final double original = tester
            .getSize(find.byType(RecordingTranscriptControls))
            .height;
        final double top = tester.getTopLeft(list).dy;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(list),
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(RecordingTranscriptControls)).height,
          original,
        );
        expect(tester.getTopLeft(list).dy, top);
        expect(find.text('К текущему моменту').hitTestable(), findsOneWidget);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(list),
            scrollDelta: const Offset(0, -120),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('К текущему моменту').hitTestable(), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'distinguishes empty, unreadable and currently generating transcripts',
      (WidgetTester tester) async {
        repository.saved = transcript(count: 0);
        await show(tester);
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(find.textContaining('речь не обнаружена —'), findsOneWidget);
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        repository.failure = const FormatException('private path');
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(
          find.text('Не удалось прочитать расшифровку. Попробуйте ещё раз.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        repository.failure = null;
        controller.activeId = item.id;
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pump();
        expect(
          find.text('Расшифровка ещё создаётся. Дождитесь завершения.'),
          findsOneWidget,
        );
        controller.activeId = null;
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'a closed listening pane stays closed when its transcript becomes ready',
      (WidgetTester tester) async {
        await show(tester);
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Скрыть текст'));
        await tester.pumpAndSettle();
        repository.saved = transcript();
        await controller.load(item);
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsNothing);
        expect(find.textContaining('выберите любой формат'), findsNothing);
        expect(find.text('Слушать с текстом'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'reading saved text keeps both action buttons stable without a loader',
      (WidgetTester tester) async {
        repository.saved = transcript();
        await controller.load(item);
        await show(tester);
        final Finder export = find.widgetWithText(
          TranscriptActionButton,
          'Показать расшифровку',
        );
        final Finder listening = find.widgetWithText(
          TranscriptActionButton,
          'Слушать с текстом',
        );
        final Rect exportBefore = tester.getRect(export);
        final Rect listeningBefore = tester.getRect(listening);
        repository.gate = Completer<RecordingTranscript?>();
        try {
          await tester.tap(listening);
          await tester.pump();
          expect(find.byType(VelesActivityIndicator), findsNothing);
          expect(tester.getRect(export), exportBefore);
          expect(tester.getRect(listening), listeningBefore);
          await tester.tap(listening);
          expect(repository.reads, 2);
        } finally {
          repository.gate!.complete(repository.saved);
        }
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    testWidgets(
      'ignores a pending load after closing and prevents repeated requests',
      (WidgetTester tester) async {
        repository.gate = Completer<RecordingTranscript?>();
        await show(tester);
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pump();
        await tester.tap(find.text('Слушать с текстом'));
        expect(repository.reads, 1);
        await tester.pumpWidget(const SizedBox());
        repository.gate!.complete(transcript());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('resets the mode when selecting another recording', (
      WidgetTester tester,
    ) async {
      repository.saved = transcript();
      await show(tester);
      await tester.tap(find.text('Слушать с текстом'));
      await tester.pumpAndSettle();
      final AudioRecording other = AudioRecording(
        id: 'b',
        createdAt: item.createdAt,
        durationMs: item.durationMs,
        status: item.status,
        microphoneName: 'Mic',
      );
      await show(tester, recording: other);
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptFeed), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'click seeks, keeps playback state and clears highlights in silence',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active)
            .single
            .segment
            .text,
        'Реплика 0',
      );
      await tester.tap(find.text('Реплика 1'));
      await tester.pumpAndSettle();
      expect(native.seeks.last, 100);
      expect(playback.playing, isFalse);
      await playback.toggle();
      await tester.tap(find.text('Реплика 0'));
      await tester.pumpAndSettle();
      expect(native.seeks.last, 0);
      expect(playback.playing, isTrue);
      await playback.toggle();
      await playback.seek(190);
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active),
        isEmpty,
      );
      await playback.setBlocked(true);
      await tester.pump();
      await tester.tap(find.text('Реплика 1'));
      await tester.pumpAndSettle();
      expect(native.seeks.last, 190);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'clicking a fractional-millisecond boundary keeps the chosen cue highlighted while paused',
    (WidgetTester tester) async {
      final RecordingTranscript saved = RecordingTranscript(
        recordingId: item.id,
        audioSha256: 'a'.padLeft(64, 'a'),
        segments: [
          const TranscriptSegment(
            startSeconds: 27.429125,
            endSeconds: 37.429125,
            text: 'Предыдущая реплика',
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
          const TranscriptSegment(
            startSeconds: 37.429125,
            endSeconds: 47.429125,
            text: 'Выбранная реплика',
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      );
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: saved,
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбранная реплика'));
      await tester.pumpAndSettle();
      expect(playback.playing, isFalse);
      expect(
        native.seeks.single,
        greaterThanOrEqualTo(saved.segments[1].startSeconds * 1000),
      );
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active)
            .single
            .segment
            .text,
        'Выбранная реплика',
      );
      await playback.refresh();
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active)
            .single
            .segment
            .text,
        'Выбранная реплика',
      );
      await playback.toggle();
      native.update(position: 37480);
      await playback.refresh();
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active)
            .single
            .segment
            .text,
        'Выбранная реплика',
      );
      await playback.pause();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'manual wheel pauses follow, return restores it and distant seeks stay lazy',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(count: 1000),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TranscriptCue).evaluate().length, lessThan(30));
      final Finder list = find.byKey(
        const ValueKey<String>('transcript-feed-list'),
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(list),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(following.value, isFalse);
      await playback.seek(99020);
      await tester.pumpAndSettle();
      expect(find.text('Реплика 990'), findsNothing);
      following.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Реплика 990'), findsOneWidget);
      expect(following.value, isTrue);
      expect(find.byType(TranscriptCue).evaluate().length, lessThan(30));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'long transcript starts and ends without artificial blank space',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(count: 40),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final Finder list = find.byKey(
        const ValueKey<String>('transcript-feed-list'),
      );
      final Finder first = find.byWidgetPredicate(
        (Widget widget) =>
            widget is TranscriptCue && widget.segment.text == 'Реплика 0',
      );
      expect(
        (tester.getTopLeft(first).dy - tester.getTopLeft(list).dy).abs(),
        lessThan(1),
      );
      await playback.seek(3920);
      await tester.pumpAndSettle();
      final Finder last = find.byWidgetPredicate(
        (Widget widget) =>
            widget is TranscriptCue && widget.segment.text == 'Реплика 39',
      );
      expect(
        (tester.getBottomRight(last).dy - tester.getBottomRight(list).dy).abs(),
        lessThan(1),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('short transcripts use only their content height', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      VelesApp(
        home: TranscriptFeed(
          following: following,
          transcript: transcript(count: 3),
          playback: playback,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder list = find.byKey(
      const ValueKey<String>('transcript-feed-list'),
    );
    expect(tester.getSize(list).height, lessThan(280));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'wheel over a short transcript does not disable automatic following',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(count: 3),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final Finder list = find.byKey(
        const ValueKey<String>('transcript-feed-list'),
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(list),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pumpAndSettle();
      expect(following.value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('starting playback restores following after manual browsing', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      VelesApp(
        home: TranscriptFeed(
          following: following,
          transcript: transcript(count: 1000),
          playback: playback,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder list = find.byKey(
      const ValueKey<String>('transcript-feed-list'),
    );
    await tester.drag(list, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(following.value, isFalse);
    await playback.toggle();
    await tester.pumpAndSettle();
    expect(following.value, isTrue);
    await playback.pause();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'centers an interior cue and animates emphasis without changing row height',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(count: 12),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final Finder list = find.byKey(
        const ValueKey<String>('transcript-feed-list'),
      );
      final Finder incoming = find.byWidgetPredicate(
        (Widget widget) =>
            widget is TranscriptCue && widget.segment.text == 'Реплика 1',
      );
      final Finder transition = find.descendant(
        of: incoming,
        matching: find.byType(ScaleTransition),
      );
      final double initialScale = tester
          .widget<ScaleTransition>(transition)
          .scale
          .value;
      final double rowHeight = tester.getSize(incoming).height;
      await playback.seek(120);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final double intermediateScale = tester
          .widget<ScaleTransition>(transition)
          .scale
          .value;
      expect(intermediateScale, greaterThan(initialScale));
      expect(intermediateScale, lessThan(1));
      expect(tester.getSize(incoming).height, rowHeight);
      await tester.pumpAndSettle();
      expect(tester.widget<ScaleTransition>(transition).scale.value, 1);
      for (final int position in [520, 720]) {
        await playback.seek(position.toDouble());
        await tester.pumpAndSettle();
        final Finder active = find.byWidgetPredicate(
          (Widget widget) => widget is TranscriptCue && widget.active,
        );
        expect(
          (tester.getCenter(active).dy - tester.getCenter(list).dy).abs(),
          lessThan(1),
        );
        final AnimatedScale focus = tester.widget<AnimatedScale>(
          find.descendant(of: active, matching: find.byType(AnimatedScale)),
        );
        expect(focus.scale, 1);
        expect(focus.duration, greaterThan(Duration.zero));
        final Finder neighbour = find
            .byWidgetPredicate(
              (Widget widget) => widget is TranscriptCue && !widget.active,
            )
            .first;
        expect(
          tester
              .widget<AnimatedScale>(
                find.descendant(
                  of: neighbour,
                  matching: find.byType(AnimatedScale),
                ),
              )
              .scale,
          lessThan(focus.scale),
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'native position updates move the text automatically without disabling follow',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(count: 1000),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      native.update(position: 70020);
      await playback.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Реплика 700'), findsOneWidget);
      final Finder active = find.byWidgetPredicate(
        (Widget widget) => widget is TranscriptCue && widget.active,
      );
      final Finder list = find.byKey(
        const ValueKey<String>('transcript-feed-list'),
      );
      expect(
        (tester.getCenter(active).dy - tester.getCenter(list).dy).abs(),
        lessThan(1),
      );
      expect(following.value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'rapid text clicks preserve speed, settle on the last seek and handle the end',
    (WidgetTester tester) async {
      await playback.setSpeed(2);
      await tester.pumpWidget(
        VelesApp(
          home: TranscriptFeed(
            following: following,
            transcript: transcript(),
            playback: playback,
          ),
        ),
      );
      await tester.pumpAndSettle();
      native.seekGate = Completer<void>();
      await tester.tap(find.text('Реплика 1'));
      await tester.pump();
      await tester.tap(find.text('Реплика 0'));
      await tester.pump();
      native.seekGate!.complete();
      await tester.pumpAndSettle();
      expect(native.seeks.last, 0);
      expect(playback.speed, 2);
      expect(playback.playing, isFalse);
      await playback.seek(playback.durationMs.toDouble());
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .where((TranscriptCue cue) => cue.active),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('closing during a scroll transition releases its ticker', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      VelesApp(
        home: TranscriptFeed(
          following: following,
          transcript: transcript(count: 1000),
          playback: playback,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await playback.seek(50020);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'replacing a manually browsed transcript resumes follow without rebuilding an ancestor during build',
    (WidgetTester tester) async {
      final ValueNotifier<RecordingTranscript> saved = ValueNotifier(
        transcript(count: 1000),
      );
      addTearDown(saved.dispose);
      await playback.seek(50020);
      try {
        await tester.pumpWidget(
          VelesApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: following,
              builder: (BuildContext context, bool _, Widget? child) =>
                  ValueListenableBuilder<RecordingTranscript>(
                    valueListenable: saved,
                    builder:
                        (
                          BuildContext context,
                          RecordingTranscript value,
                          Widget? child,
                        ) => TranscriptFeed(
                          transcript: value,
                          playback: playback,
                          following: following,
                        ),
                  ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final Finder list = find.byKey(
          const ValueKey<String>('transcript-feed-list'),
        );
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(list),
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pumpAndSettle();
        expect(following.value, isFalse);
        saved.value = transcript(count: 1000, longText: true);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(following.value, isTrue);
        expect(
          tester
              .widgetList<TranscriptCue>(find.byType(TranscriptCue))
              .any(
                (TranscriptCue cue) =>
                    cue.active && cue.segment.text.startsWith('Реплика 500 —'),
              ),
          isTrue,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'long wrapped text fits a narrow window at doubled scale with reduced motion',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        VelesApp(
          home: Builder(
            builder: (BuildContext context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(2),
                disableAnimations: true,
              ),
              child: TranscriptFeed(
                following: following,
                transcript: transcript(longText: true),
                playback: playback,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await playback.seek(3020);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widgetList<TranscriptCue>(find.byType(TranscriptCue))
            .any(
              (TranscriptCue cue) =>
                  cue.active && cue.segment.text.startsWith('Реплика 30 —'),
            ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _Repository extends RecordingsRepository {
  _Repository(super.store);
  RecordingTranscript? saved;
  FormatException? failure;
  Completer<RecordingTranscript?>? gate;
  int reads = 0;
  @override
  Future<RecordingTranscript?> transcript(AudioRecording item) async {
    reads++;
    if (failure case final FormatException error) throw error;
    return gate?.future ?? saved;
  }
}
