import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/recording/recording_native.dart';
import 'package:veles_desktop/data/services/recording/audio_channel.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/data/services/storage/recording_files.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recordings_page.dart';

void main() {
  late Directory root;
  late LocalDataStore store;
  late RecordingsRepository repository;
  late ImportNative native;
  late RecordingController controller;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('veles-import-controller-');
    store = await LocalDataStore.open(
      paths: DataPaths(root),
      appVersion: 'test',
    );
    repository = RecordingsRepository(store);
    native = ImportNative();
    controller = RecordingController(repository, native: native)
      ..initialized = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, (_) async => null);
  });
  tearDown(() async {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioChannel, null);
    await store.close();
    await root.delete(recursive: true);
  });

  Future<AudioRecording> prepared() async {
    final AudioRecording item = AudioRecording(
      id: 'a2222222-2222-4222-8222-222222222222',
      createdAt: DateTime.now(),
      durationMs: 2000,
      status: RecordingStatus.ready,
      origin: RecordingOrigin.imported,
      audioFileName: 'Импортированная встреча.mp3',
    );
    final Directory stage = Directory(
      p.join(store.paths.audioImport.path, item.id),
    );
    await stage.create(recursive: true);
    await File(p.join(stage.path, item.audioFileName)).writeAsBytes([1, 2, 3]);
    await File(p.join(stage.path, RecordingFiles.manifestName))
        .writeAsString(jsonEncode(item.toMap()));
    native.value = item;
    return item;
  }

  test(
    'publishes the import once without selecting or playing audio',
    () async {
      final AudioRecording item = await prepared();
      final AudioRecording? result = await controller.importAudio();
      expect(result?.id, item.id);
      expect(controller.recordings.single.id, item.id);
      expect(controller.playback.selected, isNull);
      expect(controller.transcription.result(item.id), isNull);
      expect(native.finished, [item.id]);
      expect(controller.importing, isFalse);
    },
  );

  test(
    'cancelled selection does not add a recording or show an error',
    () async {
      expect(await controller.importAudio(), isNull);
      expect(controller.recordings, isEmpty);
      expect(controller.importError, isNull);
      expect(controller.busy, isFalse);
    },
  );

  test(
    'known import failures have a readable message and allow retry',
    () async {
      native.failure = PlatformException(
        code: 'audio_import',
        message: 'Недостаточно свободного места для добавления аудио.',
      );
      await controller.importAudio();
      expect(
        controller.importError,
        'Недостаточно свободного места для добавления аудио.',
      );
      expect(controller.recordings, isEmpty);
      native.failure = null;
      await prepared();
      await controller.importAudio();
      expect(controller.recordings, hasLength(1));
      expect(controller.importError, isNull);
    },
  );

  test(
    'quit cancels a pending importer before waiting for busy work',
    () async {
      await controller.initialize();
      native.gate = Completer<AudioRecording?>();
      final Future<AudioRecording?> importing = controller.importAudio();
      expect(controller.importing, isTrue);
      await native.quit!().timeout(const Duration(seconds: 2));
      expect(await importing, isNull);
      expect(native.didQuit, isTrue);
      expect(controller.busy, isFalse);
    },
  );

  test('cleanup failures preserve the original import error', () async {
    const String message =
        'Недостаточно свободного места для добавления аудио.';
    native.failure = PlatformException(code: 'audio_import', message: message);
    native.cleanupFailure = PlatformException(
      code: 'audio_import',
      message: 'Не удалось очистить временные файлы.',
    );
    expect(await controller.importAudio(), isNull);
    expect(controller.importError, message);
    expect(controller.recordings, isEmpty);
    expect(controller.busy, isFalse);
    expect(controller.importing, isFalse);
  });

  test(
    'capture preparation, recording and finalization prevent import',
    () async {
      for (final CapturePhase phase in [
        CapturePhase.preparing,
        CapturePhase.recording,
        CapturePhase.finalizing,
      ]) {
        controller.snapshot = RecordingSnapshot(phase: phase);
        expect(controller.canImport, isFalse);
        expect(await controller.importAudio(), isNull);
      }
      expect(native.requests, 0);
    },
  );

  testWidgets(
    'button prevents duplicate requests and reveals the imported card',
    (WidgetTester tester) async {
      final AudioRecording item = AudioRecording(
        id: 'a2222222-2222-4222-8222-222222222222',
        createdAt: DateTime.now(),
        durationMs: 2000,
        status: RecordingStatus.ready,
        origin: RecordingOrigin.imported,
        audioFileName: 'Импортированная встреча.mp3',
      );
      controller.dispose();
      controller = RecordingController(_MemoryRepository(store), native: native)
        ..initialized = true;
      native.gate = Completer<AudioRecording?>();
      await tester.pumpWidget(
        VelesApp(home: RecordingsPage(controller: controller)),
      );
      await tester.tap(find.text('Добавить аудио'));
      await tester.pump();
      expect(find.text('Добавляем аудио…'), findsOneWidget);
      await controller.importAudio();
      expect(native.requests, 1);
      native.gate!.complete(item);
      await tester.pumpAndSettle();
      expect(find.text('Импортированная встреча'), findsOneWidget);
      expect(find.text('1 запись'), findsOneWidget);
      expect(controller.playback.selected, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('import actions fit a narrow window at doubled text scale', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      VelesApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: RecordingsPage(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Добавить аудио'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

class ImportNative extends RecordingNative {
  AudioRecording? value;
  PlatformException? failure;
  PlatformException? cleanupFailure;
  Completer<AudioRecording?>? gate;
  Future<void> Function()? quit;
  int requests = 0;
  bool didQuit = false;
  final List<String> finished = [];

  @override
  void onQuit(
    Future<void> Function()? callback, {
    void Function()? onSettings,
  }) {
    quit = callback;
  }

  @override
  Future<void> configure(String root) async {}
  @override
  Future<void> activate() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<RecordingSnapshot> snapshot() async => const RecordingSnapshot();
  @override
  Future<AudioRecording?> importAudio() async {
    requests++;
    if (failure case final PlatformException error) throw error;
    return gate?.future ?? value;
  }

  @override
  Future<void> finishAudioImport(String id) async {
    finished.add(id);
  }

  @override
  Future<void> cancelAudioImport() async {
    if (gate case final Completer<AudioRecording?> pending) {
      if (!pending.isCompleted) {
        pending.completeError(PlatformException(code: 'cancelled'));
      }
    }
    if (cleanupFailure case final PlatformException error) throw error;
  }

  @override
  Future<void> finishQuit() async {
    didQuit = true;
  }
}

class _MemoryRepository extends RecordingsRepository {
  _MemoryRepository(super.store);
  List<AudioRecording> records = [];
  @override
  Future<void> publishImport(AudioRecording recording) async {
    records = [recording];
  }

  @override
  Future<List<AudioRecording>> list() async => records;
}
