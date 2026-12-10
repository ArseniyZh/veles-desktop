import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/local_data_store.dart';
import 'package:veles_desktop/ui/features/recordings/components/waveform_seek_bar.dart';
import 'package:veles_desktop/ui/features/recordings/recording_controller.dart';
import 'package:veles_desktop/ui/features/recordings/recording_date.dart';
import 'package:veles_desktop/ui/features/recordings/recordings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('io.github.velesui/recording');
  const String id = 'a2222222-2222-4222-8222-222222222222';
  late Directory sandbox;
  late LocalDataStore store;
  late RecordingController controller;
  late Map<String, Object?> state;
  late List<String> calls;
  late List<String> loadedPaths;
  bool denyStart = false;
  Completer<void>? configureGate;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('veles-controller-test-');
    store = await LocalDataStore.open(
      paths: DataPaths(sandbox),
      appVersion: 'test',
    );
    controller = RecordingController(RecordingsRepository(store));
    calls = [];
    loadedPaths = [];
    denyStart = false;
    configureGate = null;
    state = {
      'phase': 'idle',
      'elapsedMs': 0,
      'systemLevel': 0.0,
      'microphoneLevel': 0.0,
      'playing': false,
      'positionMs': 0,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'configure':
              await configureGate?.future;
              return null;
            case 'status':
              return state;
            case 'start':
              if (denyStart) {
                throw PlatformException(
                  code: 'recording',
                  message: 'Разрешите микрофон',
                );
              }
              state['phase'] = 'recording';
              return null;
            case 'stop':
              state['phase'] = 'idle';
              return null;
            case 'loadPlayback':
              final Object? arguments = call.arguments;
              if (arguments case {'path': final String path}) {
                loadedPaths.add(path);
              }
              return {
                'recordingId': arguments is Map ? arguments['id'] : null,
                'phase': 'paused',
                'positionMs': 0,
                'durationMs': 2000,
                'revision': 1,
              };
            case 'seek':
              if (call.arguments case {
                'id': final String recordingId,
                'positionMs': final int position,
              }) {
                return {
                  'recordingId': recordingId,
                  'phase': 'paused',
                  'positionMs': position,
                  'durationMs': 2000,
                  'revision': 2,
                };
              }
              throw ArgumentError('Некорректная тестовая перемотка.');
            case 'playbackStatus':
            case 'pause':
              return {
                'phase': 'idle',
                'positionMs': 0,
                'durationMs': 0,
                'revision': 0,
              };
            case 'play':
              if (call.arguments case {'id': final String recordingId}) {
                return {
                  'recordingId': recordingId,
                  'phase': 'playing',
                  'positionMs': 600,
                  'durationMs': 2000,
                  'revision': 3,
                };
              }
              throw ArgumentError('Некорректный тестовый запуск плеера.');
            case 'waveform':
              return {
                'durationMs': 2000,
                'intervalMs': 50,
                'peaks': List<double>.filled(40, 0),
                'rms': List<double>.filled(40, 0),
              };
            case 'acknowledge':
              state.remove('completed');
              return null;
            default:
              return null;
          }
        });
  });
  tearDown(() async {
    controller.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await store.close();
    await sandbox.delete(recursive: true);
  });

  testWidgets('Repeated header taps collapse and reopen the same player', (
    WidgetTester tester,
  ) async {
    controller.dispose();
    controller = RecordingController(_NoTranscriptRepository(store));
    final AudioRecording item = AudioRecording(
      id: id,
      createdAt: DateTime.utc(2026),
      durationMs: 2000,
      status: RecordingStatus.ready,
      microphoneName: 'Mic',
    );
    controller.recordings = [item];
    try {
      await tester.pumpWidget(
        VelesApp(home: RecordingsPage(controller: controller)),
      );
      final Finder header = find.text(RecordingDate.title(item.createdAt));
      expect(find.byType(WaveformSeekBar), findsNothing);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byType(WaveformSeekBar), findsOneWidget);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byType(WaveformSeekBar), findsNothing);
      expect(controller.playback.expanded, isFalse);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byType(WaveformSeekBar), findsOneWidget);
      expect(
        calls.where((String method) => method == 'loadPlayback'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final bool playing in [false, true]) {
    test('renames and deletes actual files with playing=$playing', () async {
      final AudioRecording item = AudioRecording(
        id: id,
        createdAt: DateTime.utc(2026, 12, 10),
        durationMs: 2000,
        status: RecordingStatus.ready,
        microphoneName: 'Mic',
      );
      final Directory folder = Directory(
        p.join(controller.repository.working.path, id),
      );
      await folder.create(recursive: true);
      await File(p.join(folder.path, 'session.json'))
          .writeAsString(jsonEncode(item.toMap()));
      await File(p.join(folder.path, item.audioFileName))
          .writeAsBytes([1, 2, 3]);
      await File(p.join(folder.path, 'system.caf')).writeAsBytes([4]);
      await controller.repository.publish(item);
      final String originalPath = controller.repository.audioPath(item);
      await controller.initialize();
      await controller.select(item);
      await controller.playback.seek(600);
      if (playing) await controller.playback.toggle();
      await controller.rename(item, 'Рабочая встреча');
      expect(controller.error, isNull);
      expect(controller.recordings.single.title, 'Рабочая встреча');
      expect(
        controller.playback.selected?.audioFileName,
        'Рабочая встреча.wav',
      );
      expect(controller.playback.positionMs, closeTo(600, 150));
      expect(controller.playback.playing, playing);
      expect(loadedPaths.last, endsWith('Рабочая встреча.wav'));
      expect(
        calls.lastIndexOf('closePlayback'),
        lessThan(calls.lastIndexOf('loadPlayback')),
      );
      expect(await File(originalPath).exists(), isFalse);
      expect(await File(loadedPaths.last).readAsBytes(), [1, 2, 3]);
      await controller.delete(controller.recordings.single);
      expect(controller.error, isNull);
      expect(controller.recordings, isEmpty);
      expect(controller.playback.selected, isNull);
      expect(controller.waveform.data, isNull);
      expect(calls, contains('forgetWaveform'));
      expect(await Directory(p.dirname(originalPath)).exists(), isFalse);
      await controller.repository.reconcile();
      expect(await controller.repository.list(), isEmpty);
    });
  }

  test(
    'activates only after storage recovery and surfaces permission failures',
    () async {
      await controller.initialize();
      expect(controller.initialized, isTrue);
      expect(calls.take(2), ['configure', 'activate']);
      denyStart = true;
      await controller.toggle();
      expect(controller.error, contains('Разрешите микрофон'));
      expect(controller.busy, isFalse);
      denyStart = false;
      await controller.toggle();
      expect(controller.error, isNull);
      expect(controller.snapshot.phase.name, 'recording');
    },
  );

  test(
    'does not activate capture after disposal during configuration',
    () async {
      configureGate = Completer<void>();
      final RecordingController abandoned = RecordingController(
        controller.repository,
      );
      final Future<void> initialization = abandoned.initialize();
      await Future<void>.delayed(Duration.zero);
      abandoned.dispose();
      configureGate!.complete();
      await initialization;
      expect(abandoned.initialized, isFalse);
      expect(calls, ['configure']);
    },
  );

  test(
    'closes storage after capture stops and before confirming native quit',
    () async {
      await controller.initialize();
      final Completer<ByteData?> reply = Completer<ByteData?>();
      TestDefaultBinaryMessengerBinding.instance.channelBuffers.push(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('quitRequested')),
        reply.complete,
      );
      final ByteData? result = await reply.future;
      expect(result, isNotNull);
      expect(channel.codec.decodeEnvelope(result!), isNull);
      expect(calls.sublist(calls.length - 3), ['stop', 'status', 'finishQuit']);
      final LocalDataStore reopened = await LocalDataStore.open(
        paths: DataPaths(sandbox),
        appVersion: 'reopened',
      );
      await reopened.close();
    },
  );

  test(
    'publishes the completed native session before acknowledging it',
    () async {
      await controller.initialize();
      final Map<String, Object?> item = {
        'id': id,
        'createdAt': '2026-12-10T09:00:00Z',
        'durationMs': 2000,
        'status': 'ready',
        'microphoneName': 'Microphone',
      };
      final Directory folder = Directory(
        p.join(controller.repository.working.path, id),
      );
      await folder.create();
      await File(p.join(folder.path, 'session.json'))
          .writeAsString(jsonEncode(item));
      await File(p.join(folder.path, 'recording.m4a')).writeAsBytes([1]);
      state['completed'] = item;
      await controller.toggle();
      expect(controller.recordings.single.id, id);
      expect(
        calls.indexOf('acknowledge'),
        lessThan(calls.indexOf('loadPlayback')),
      );
      expect(calls.indexOf('acknowledge'), lessThan(calls.indexOf('waveform')));
      expect(await folder.exists(), isFalse);
    },
  );

  test(
    'keeps an unpublishable session pending without acknowledging data loss',
    () async {
      await controller.initialize();
      state['completed'] = {
        'id': id,
        'createdAt': '2026-12-10T09:00:00Z',
        'durationMs': 2000,
        'status': 'ready',
        'microphoneName': 'Microphone',
      };
      await controller.toggle();
      expect(controller.error, isNotNull);
      expect(calls, isNot(contains('acknowledge')));
      expect(controller.recordings, isEmpty);
    },
  );
}

class _NoTranscriptRepository extends RecordingsRepository {
  _NoTranscriptRepository(super.store);

  @override
  Future<RecordingTranscript?> transcript(AudioRecording item) async => null;
}
