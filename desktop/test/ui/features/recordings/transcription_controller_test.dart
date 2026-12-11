import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/recording/transcription_native.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcription_button.dart';
import 'package:veles_desktop/ui/features/recordings/components/recording_transcript_controls.dart';
import 'package:veles_desktop/ui/features/recordings/components/transcript_feed.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

import '../../../support/fake_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final AudioRecording item = AudioRecording(
    id: 'a2222222-2222-4222-8222-222222222222',
    createdAt: DateTime.utc(2026),
    durationMs: 2000,
    status: RecordingStatus.ready,
    microphoneName: 'Mic',
  );
  late Directory root;
  late LocalDataStore store;
  late _Repository repository;
  late _Native native;
  late TranscriptionController controller;
  setUp(() async {
    root = await Directory.systemTemp.createTemp(
      'veles-transcription-controller-',
    );
    store = await LocalDataStore.open(
      paths: DataPaths(root),
      appVersion: 'test',
    );
    repository = _Repository(store);
    native = _Native();
    controller = TranscriptionController(repository, native: native);
  });
  tearDown(() async {
    await controller.close();
    controller.dispose();
    await store.close();
    await root.delete(recursive: true);
  });

  test(
    'generates once and reveals the saved transcript on every later request',
    () async {
      await controller.request(item);
      expect(controller.result(item.id)?.text, 'Готовая расшифровка');
      expect(controller.error(item.id), isNull);
      expect(native.preparations, 1);
      expect(native.runs, 1);
      expect(native.paths, ['/recording/Без названия.txt']);
      await controller.request(item);
      expect(native.runs, 1);
      expect(native.paths, hasLength(2));
      expect(controller.busy, isFalse);
    },
  );

  test(
    'tracks diarization and recognition before publishing the result',
    () async {
      native.stage = TranscriptionStage.diarizing;
      native.gate = Completer<String>();
      final List<TranscriptionPhase> phases = [];
      final Completer<void> recognizing = Completer<void>();
      controller.addListener(() {
        phases.add(controller.phase);
        if (controller.phase == TranscriptionPhase.recognizing &&
            !recognizing.isCompleted) {
          recognizing.complete();
        }
      });
      final Future<void> work = controller.request(item);
      await Future<void>.delayed(Duration.zero);
      expect(controller.phase, TranscriptionPhase.diarizing);
      native.stage = TranscriptionStage.recognizing;
      await recognizing.future.timeout(const Duration(seconds: 2));
      expect(controller.phase, TranscriptionPhase.recognizing);
      native.gate!.complete('Первая реплика.');
      await work;
      expect(phases, contains(TranscriptionPhase.saving));
      expect(
        controller.result(item.id)?.segments.single.attribution,
        isA<SpeakerAttribution>().having(
          (SpeakerAttribution value) => value.id,
          'id',
          1,
        ),
      );
    },
  );

  test(
    'switches export formats without preparing or running Core twice',
    () async {
      await controller.request(item, format: TranscriptFormat.plain);
      expect(repository.savedFormat, TranscriptFormat.plain);
      await controller.request(item, format: TranscriptFormat.speakers);
      expect(native.preparations, 1);
      expect(native.runs, 1);
      expect(native.paths, [
        '/recording/Без названия — текст.txt',
        '/recording/Без названия.txt',
      ]);
    },
  );

  test('blocks duplicate work and cancels Core before closing', () async {
    native.gate = Completer<String>();
    final Future<void> work = controller.request(item);
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, TranscriptionPhase.recognizing);
    await controller.request(item);
    expect(native.runs, 1);
    await controller.close();
    await work;
    expect(controller.busy, isFalse);
    expect(repository.saved, isNull);
    expect(native.paths, isEmpty);
    expect(controller.error(item.id), isNull);
  });

  test('does not open Finder when closing during TXT creation', () async {
    await controller.request(item);
    native.paths.clear();
    repository.pathGate = Completer<String>();
    final Future<void> work = controller.request(
      item,
      format: TranscriptFormat.plain,
    );
    await Future<void>.delayed(Duration.zero);
    final Future<void> closing = controller.close();
    repository.pathGate!.complete('/recording/Без названия — текст.txt');
    await Future.wait<void>([work, closing]);
    expect(native.paths, isEmpty);
    expect(controller.error(item.id), isNull);
    expect(controller.busy, isFalse);
  });

  test(
    'a progress failure cancels recognition and remains retryable',
    () async {
      native.gate = Completer<String>();
      native.progressFailure = PlatformException(
        code: 'progress',
        message: 'Не удалось прочитать стадию Core',
      );
      await controller.request(item).timeout(const Duration(seconds: 2));
      expect(controller.error(item.id), 'Не удалось прочитать стадию Core');
      expect(controller.busy, isFalse);
      expect(native.gate!.isCompleted, isTrue);
      expect(repository.saved, isNull);
      expect(native.paths, isEmpty);

      native.gate = null;
      native.progressFailure = null;
      await controller.request(item);
      expect(controller.error(item.id), isNull);
      expect(controller.result(item.id)?.text, 'Готовая расшифровка');
    },
  );

  test(
    'failure is retryable and silence is remembered without opening Finder',
    () async {
      native.failure = PlatformException(
        code: 'core',
        message: 'Модель недоступна',
      );
      await controller.request(item);
      expect(controller.error(item.id), 'Модель недоступна');
      expect(repository.saved, isNull);
      native.failure = null;
      native.text = ' \n';
      await controller.request(item);
      expect(controller.error(item.id), isNull);
      expect(controller.result(item.id)?.hasSpeech, isFalse);
      expect(native.paths, isEmpty);
      await controller.request(item);
      expect(native.runs, 2);
    },
  );

  test(
    'checks source changes again before showing an existing result',
    () async {
      await controller.request(item);
      repository.saved = null;
      await controller.request(item);
      expect(native.runs, 2);
    },
  );

  test('cleanup failure preserves the original transcription error', () async {
    native.failure = PlatformException(
      code: 'core',
      message: 'Модель недоступна',
    );
    native.cleanupFailure = PlatformException(
      code: 'cleanup',
      message: 'Нет доступа к временному каталогу',
    );
    await controller.request(item);
    expect(controller.error(item.id), contains('Модель недоступна'));
    expect(
      controller.error(item.id),
      contains('Нет доступа к временному каталогу'),
    );
    native.cleanupFailure = null;
  });

  test(
    'prepares the canonical source path instead of a stale recording name',
    () async {
      repository.sourcePath = '/recording/Переименовано.wav';
      await controller.request(item);
      expect(native.preparedPaths, ['/recording/Переименовано.wav']);
    },
  );

  test('does not start while the recording library is being changed', () async {
    await controller.close();
    controller.dispose();
    bool allowed = false;
    controller = TranscriptionController(
      repository,
      native: native,
      canStart: () => allowed,
    );
    await controller.request(item);
    expect(repository.reads, 0);
    expect(native.preparations, 0);
    allowed = true;
    await controller.request(item);
    expect(native.preparations, 1);
  });

  test('reopening refreshes a previously empty transcript', () async {
    repository.saved = RecordingTranscript(
      recordingId: item.id,
      audioSha256: 'a'.padLeft(64, 'a'),
      segments: const [],
    );
    await controller.load(item);
    repository.saved = RecordingTranscript(
      recordingId: item.id,
      audioSha256: 'a'.padLeft(64, 'a'),
      segments: const [
        TranscriptSegment(
          startSeconds: 0,
          endSeconds: 2,
          text: 'Обновлённый результат',
          timing: TranscriptTiming.chunk,
          attribution: SpeakerAttribution(1),
        ),
      ],
    );
    await controller.load(item);
    expect(controller.result(item.id)?.text, 'Обновлённый результат');
  });

  test('forget waits for an in-flight metadata read', () async {
    repository.readGate = Completer<RecordingTranscript?>();
    final Future<void> reading = controller.load(item);
    final Future<void> forgotten = Future<void>.sync(
      () => controller.forget(item.id),
    );
    repository.readGate!.complete(
      RecordingTranscript(
        recordingId: item.id,
        audioSha256: 'a'.padLeft(64, 'a'),
        segments: const [
          TranscriptSegment(
            startSeconds: 0,
            endSeconds: 2,
            text: 'Результат',
            timing: TranscriptTiming.chunk,
            attribution: SpeakerAttribution(1),
          ),
        ],
      ),
    );
    await reading;
    await forgotten;
    expect(controller.result(item.id), isNull);
  });

  test(
    'close requested by a listener does not start storage or Core work',
    () async {
      Future<void>? closing;
      controller.addListener(() {
        if (controller.busy) closing ??= controller.close();
      });
      await controller.request(item);
      await closing;
      expect(repository.reads, 0);
      expect(native.preparations, 0);
      expect(controller.busy, isFalse);
    },
  );

  for (final TranscriptFormat format in TranscriptFormat.values) {
    testWidgets('open listening pane updates after $format transcription', (
      WidgetTester tester,
    ) async {
      final FakePlayback audio = FakePlayback();
      final PlaybackController playback = PlaybackController(
        audioPath: repository.audioPath,
        native: audio,
      );
      addTearDown(playback.dispose);
      await playback.select(item);
      int openings = 0;
      try {
        await tester.pumpWidget(
          VelesApp(
            home: SingleChildScrollView(
              child: RecordingTranscriptControls(
                recording: item,
                transcription: controller,
                playback: playback,
                onOpened: () => openings++,
              ),
            ),
          ),
        );
        await tester.tap(find.text('Слушать с текстом'));
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsNothing);
        expect(
          find.textContaining('«Обычный текст» или «Таймкоды и спикеры»'),
          findsOneWidget,
        );
        await tester.tap(find.text('Получить расшифровку'));
        await tester.pumpAndSettle();
        native.gate = Completer<String>();
        await tester.tap(
          find.text(
            format == TranscriptFormat.plain
                ? 'Обычный текст'
                : 'Таймкоды и спикеры',
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.text('Расшифровка ещё создаётся. Дождитесь завершения.'),
          findsOneWidget,
        );
        native.gate!.complete('Готовая расшифровка');
        await tester.pumpAndSettle();
        expect(find.byType(TranscriptFeed), findsOneWidget);
        expect(find.text('Готовая расшифровка'), findsOneWidget);
        expect(
          find.textContaining('Текст появится здесь автоматически'),
          findsNothing,
        );
        expect(repository.savedFormat, format);
        expect(openings, 1);
        expect(audio.plays, 0);
        expect(audio.seeks, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        if (native.gate case final Completer<String> gate) {
          if (!gate.isCompleted) gate.complete('Готовая расшифровка');
        }
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await controller.close();
          await store.close();
        });
      }
    });
    testWidgets(
      'button selects $format, shows progress and fits doubled text',
      (tester) async {
        tester.view.physicalSize = const Size(420, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        native.gate = Completer<String>();
        await tester.pumpWidget(
          VelesApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(2)),
                child: TranscriptionButton(
                  recording: item,
                  controller: controller,
                ),
              ),
            ),
          ),
        );
        expect(find.text('Получить расшифровку'), findsOneWidget);
        await tester.tap(find.text('Получить расшифровку'));
        await tester.pumpAndSettle();
        expect(find.text('Обычный текст'), findsOneWidget);
        expect(find.byType(PopupMenuItem<TranscriptFormat>), findsNWidgets(2));
        await tester.tap(
          find.text(
            format == TranscriptFormat.plain
                ? 'Обычный текст'
                : 'Таймкоды и спикеры',
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Расшифровываем…'), findsOneWidget);
        expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNull,
        );
        native.gate!.complete('Готовый результат');
        await tester.pumpAndSettle();
        expect(find.text('Показать расшифровку'), findsOneWidget);
        expect(repository.savedFormat, format);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await controller.close();
          await store.close();
        });
      },
    );
  }
}

class _Repository extends RecordingsRepository {
  _Repository(super.store);
  RecordingTranscript? saved;
  TranscriptFormat? savedFormat;
  Completer<RecordingTranscript?>? readGate;
  Completer<String>? pathGate;
  int reads = 0;
  String sourcePath = '/recording/Без названия.wav';
  @override
  Future<RecordingTranscript?> transcript(AudioRecording item) async {
    reads++;
    return readGate?.future ?? Future<RecordingTranscript?>.value(saved);
  }

  @override
  Future<({String path, String sha256})> transcriptionSource(
    AudioRecording item,
  ) async => (path: sourcePath, sha256: 'a'.padLeft(64, 'a'));
  @override
  Future<void> saveTranscript(
    RecordingTranscript result, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) async {
    saved = result;
    savedFormat = format;
  }

  @override
  String audioPath(AudioRecording item) => '/recording/Без названия.wav';
  @override
  Future<String> transcriptPath(
    AudioRecording item, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) =>
      pathGate?.future ??
      Future<String>.value('/recording/${format.fileName('Без названия')}');
}

class _Native extends TranscriptionNative {
  @override
  Future<TranscriptionStage?> progress() async {
    if (progressFailure case final PlatformException error) throw error;
    return stage;
  }

  TranscriptionStage stage = TranscriptionStage.recognizing;
  int preparations = 0;
  int runs = 0;
  String text = 'Готовая расшифровка';
  PlatformException? failure;
  PlatformException? progressFailure;
  PlatformException? cleanupFailure;
  Completer<String>? gate;
  final List<String> paths = [];
  final List<String> preparedPaths = [];
  @override
  Future<void> prepare(String path) async {
    preparations++;
    preparedPaths.add(path);
  }

  @override
  Future<List<TranscriptSegment>> transcribe() async {
    runs++;
    if (failure case final PlatformException error) throw error;
    final String recognized =
        await (gate?.future ?? Future<String>.value(text));
    return recognized.trim().isEmpty
        ? []
        : [
            TranscriptSegment(
              startSeconds: 0,
              endSeconds: 2,
              text: recognized,
              timing: TranscriptTiming.chunk,
              attribution: SpeakerAttribution(1),
            ),
          ];
  }

  @override
  Future<void> cleanup() async {
    if (cleanupFailure case final PlatformException error) throw error;
    if (gate != null && !gate!.isCompleted) {
      gate!.completeError(PlatformException(code: 'cancelled'));
    }
  }

  @override
  Future<void> reveal(String path) async {
    paths.add(path);
  }
}
