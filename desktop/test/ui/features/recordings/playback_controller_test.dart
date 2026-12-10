import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/playback_snapshot.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';

import '../../../support/fake_playback.dart';

AudioRecording recording(String id) => AudioRecording(
  id: id,
  createdAt: DateTime.utc(2026),
  durationMs: 120000,
  status: RecordingStatus.ready,
  microphoneName: 'Mic',
);

void main() {
  late FakePlayback native;
  late PlaybackController controller;
  setUp(() {
    native = FakePlayback();
    controller = PlaybackController(
      audioPath: (item) => '/${item.id}.m4a',
      native: native,
    );
  });
  tearDown(() => controller.dispose());

  test(
    'native Float rounding does not trigger repeated option updates',
    () async {
      native.quantizeVolume = true;
      await controller.select(recording('a'));
      await controller.setVolume(0.3).timeout(const Duration(seconds: 2));
      expect(native.options, hasLength(1));
      expect(native.value.volume, closeTo(0.3, 0.000001));
    },
  );

  test(
    'volume and all four speeds survive seeking and switching recordings',
    () async {
      await controller.select(recording('a'));
      await controller.setVolume(0);
      for (final double speed in PlaybackSnapshot.speeds) {
        await controller.setSpeed(speed);
        expect(native.value.speed, speed);
      }
      await controller.seek(20000);
      await controller.select(recording('b'));
      expect(native.value.volume, 0);
      expect(native.value.speed, 2);
      expect(controller.volume, 0);
      expect(controller.speed, 2);
      expect(controller.playing, isFalse);
    },
  );

  test(
    'latest volume and speed win while a native update is pending',
    () async {
      await controller.select(recording('a'));
      native.optionsGate = Completer<void>();
      final Future<void> pending = controller.setVolume(0.2);
      await Future<void>.delayed(Duration.zero);
      unawaited(controller.setVolume(0.4));
      unawaited(controller.setSpeed(1.5));
      unawaited(controller.setVolume(0.8));
      native.optionsGate!.complete();
      await pending;
      expect(native.options, [(0.2, 1.0), (0.8, 1.5)]);
      expect(native.value.volume, 0.8);
      expect(native.value.speed, 1.5);
    },
  );

  test('progress uses the confirmed playback speed', () async {
    await controller.select(recording('a'));
    await controller.setSpeed(2);
    await controller.toggle();
    final Stopwatch elapsed = Stopwatch()..start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.positionMs, closeTo(elapsed.elapsedMilliseconds * 2, 20));
    await controller.setSpeed(0.5);
    elapsed.reset();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      controller.positionMs,
      closeTo(elapsed.elapsedMilliseconds * 0.5, 20),
    );
    expect(controller.playing, isTrue);
    expect(native.pauses, 0);
  });

  test('rejects invalid playback options', () {
    for (final double volume in [-0.1, 1.1, double.nan]) {
      expect(() => controller.setVolume(volume), throwsArgumentError);
    }
    for (final double speed in [0, 0.75, 2.5, double.infinity]) {
      expect(() => controller.setSpeed(speed), throwsArgumentError);
    }
  });

  test('prepares before play, seeks while paused and preserves position on repeated selection', () async {
    await controller.select(recording('a'));
    await controller.seek(45000);
    await controller.select(recording('a'));
    expect(native.loads, 1);
    expect(controller.positionMs, 45000);
    await controller.toggle();
    expect(native.value.positionMs, 45000);
    expect(controller.playing, isTrue);
  });

  test(
    'Collapsing pauses playback and reopening preserves the loaded position',
    () async {
      await controller.select(recording('a'));
      await controller.seek(45000);
      await controller.toggle();
      await controller.collapse();
      expect(controller.expanded, isFalse);
      expect(controller.playing, isFalse);
      expect(native.value.phase, PlaybackPhase.paused);
      expect(controller.positionMs, 45000);
      await controller.toggle();
      expect(native.plays, 1);
      await controller.select(recording('a'));
      expect(controller.expanded, isTrue);
      expect(controller.positionMs, 45000);
      expect(native.loads, 1);
      expect(controller.playing, isFalse);
      await controller.toggle();
      expect(controller.playing, isTrue);
    },
  );

  test(
    'A failed pause leaves the player expanded with a visible error',
    () async {
      await controller.select(recording('a'));
      await controller.toggle();
      native.failPause = true;
      await controller.collapse();
      expect(controller.expanded, isTrue);
      expect(
        controller.error,
        contains('Не удалось поставить запись на паузу.'),
      );
    },
  );

  for (final String next in ['a', 'b']) {
    test(
      'Reopening $next while a collapsed load is pending keeps the latest selection',
      () async {
        native.loadGate = Completer<void>();
        final Future<void> loading = controller.select(recording('a'));
        await Future<void>.delayed(Duration.zero);
        final Future<void> collapsed = controller.collapse();
        expect(controller.expanded, isFalse);
        final Future<void> reopened = controller.select(recording(next));
        native.loadGate!.complete();
        await Future.wait([loading, collapsed, reopened]);
        expect(controller.selected?.id, next);
        expect(controller.snapshot.recordingId, next);
        expect(controller.expanded, isTrue);
        expect(controller.playing, isFalse);
        expect(native.plays, 0);
        expect(native.loads, next == 'a' ? 1 : 2);
      },
    );
  }

  test('drag updates immediately, pauses once, commits only the final position and resumes', () async {
    await controller.select(recording('a'));
    await controller.toggle();
    controller.beginScrub(10000);
    for (int index = 0; index < 200; index++) {
      controller.updateScrub(20000 + index * 100);
    }
    expect(controller.positionMs, 39900);
    expect(controller.phase, PlaybackPhase.seeking);
    expect(native.seeks, isEmpty);
    await controller.endScrub();
    expect(native.pauses, 1);
    expect(native.seeks, [39900]);
    expect(controller.playing, isTrue);
    expect(native.plays, 2);
  });

  test('latest seek replaces queued intermediate positions', () async {
    await controller.select(recording('a'));
    native.seekGate = Completer<void>();
    final Future<void> first = controller.seek(10000);
    await Future<void>.delayed(Duration.zero);
    final Future<void> second = controller.seek(20000);
    final Future<void> third = controller.seek(30000);
    expect(controller.positionMs, 30000);
    native.seekGate!.complete();
    await Future.wait([first, second, third]);
    expect(native.seeks, [10000, 30000]);
    expect(controller.positionMs, 30000);
  });

  test('switching during preparation ignores the old file', () async {
    native.loadGate = Completer<void>();
    final Future<void> old = controller.select(recording('a'));
    final Future<void> current = controller.select(recording('b'));
    native.loadGate!.complete();
    await Future.wait([old, current]);
    expect(controller.snapshot.recordingId, 'b');
    expect(native.value.recordingId, 'b');
    expect(controller.positionMs, 0);
  });

  test('recording during drag cancels automatic playback resume', () async {
    await controller.select(recording('a'));
    await controller.toggle();
    controller.beginScrub(40000);
    await controller.setBlocked(true);
    await controller.endScrub();
    expect(controller.playing, isFalse);
    expect(native.value.phase, PlaybackPhase.paused);
    await controller.setBlocked(false);
    expect(controller.playing, isFalse);
  });

  test(
    'cancelling a drag restores position and previous playback intent',
    () async {
      await controller.select(recording('a'));
      await controller.seek(12000);
      await controller.toggle();
      controller.beginScrub(60000);
      await controller.cancelScrub();
      expect(native.seeks, [12000]);
      expect(controller.positionMs, closeTo(12000, 100));
      expect(controller.playing, isTrue);
    },
  );

  test(
    'seeking to the end does not loop and the next Play restarts playback',
    () async {
      await controller.select(recording('a'));
      await controller.toggle();
      await controller.seek(120000);
      expect(controller.playing, isFalse);
      expect(controller.snapshot.phase, PlaybackPhase.ended);
      expect(native.plays, 1);
    },
  );

  test('load failure is visible and a retry recovers', () async {
    native.failLoad = true;
    await controller.select(recording('a'));
    expect(controller.error, 'Файл отсутствует');
    native.failLoad = false;
    await controller.toggle();
    expect(controller.error, isNull);
    expect(controller.playing, isTrue);
  });

  test('selecting an unavailable recording pauses the previous file', () async {
    await controller.select(recording('a'));
    await controller.toggle();
    final AudioRecording failed = AudioRecording(
      id: 'broken',
      createdAt: DateTime.utc(2026),
      durationMs: 0,
      status: RecordingStatus.failed,
      microphoneName: 'Mic',
      warning: 'Нет доступного звука',
    );
    await controller.select(failed);
    expect(native.value.phase, PlaybackPhase.paused);
    expect(controller.snapshot.phase, PlaybackPhase.failed);
    expect(controller.error, 'Нет доступного звука');
    expect(native.loads, 1);
  });

  test('releasing a selected recording closes its file and permits loading a renamed path', () async {
    final AudioRecording item = recording('a');
    await controller.select(item);
    await controller.toggle();
    await controller.release(item.id);
    expect(controller.selected, isNull);
    expect(controller.expanded, isFalse);
    expect(controller.playing, isFalse);
    expect(native.closes, 1);
    await controller.select(item.withFileName('Новое имя.wav'));
    expect(native.loads, 2);
  });

  test(
    'releasing another recording leaves the selected player running',
    () async {
      await controller.select(recording('a'));
      await controller.toggle();
      await controller.release('b');
      expect(controller.selected?.id, 'a');
      expect(controller.playing, isTrue);
      expect(native.closes, 0);
    },
  );

  test('rejects invalid native playback states', () {
    expect(
      () => PlaybackSnapshot.decode({
        'phase': 'unknown',
        'positionMs': 0,
        'durationMs': 1,
        'revision': 0,
      }),
      throwsFormatException,
    );
  });
}
