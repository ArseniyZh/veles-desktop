import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/audio_source.dart';
import 'package:veles_desktop/data/models/recording_snapshot.dart';
import 'package:veles_desktop/data/services/recording/recording_native.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/ui/features/recordings/playback/playback_controller.dart';
import 'package:veles_desktop/ui/features/recordings/playback/waveform_controller.dart';
import 'package:veles_desktop/ui/features/recordings/transcription_controller.dart';

class RecordingController extends ChangeNotifier {
  static const Duration _pollInterval = Duration(milliseconds: 250);
  RecordingController(
    this.repository, {
    this.native = const RecordingNative(),
  }) {
    playback = PlaybackController(audioPath: repository.audioPath);
    waveform = WaveformController(audioPath: repository.audioPath);
    transcription = TranscriptionController(
      repository,
      canStart: () =>
          initialized &&
          !busy &&
          !snapshot.dictationBusy &&
          !_closing &&
          !_disposed,
    );
    transcription.addListener(_notifyState);
  }
  late final PlaybackController playback;
  late final WaveformController waveform;
  late final TranscriptionController transcription;
  final ValueNotifier<RecordingSnapshot> capture =
      ValueNotifier<RecordingSnapshot>(const RecordingSnapshot());
  final RecordingsRepository repository;
  final RecordingNative native;
  RecordingSnapshot snapshot = const RecordingSnapshot();
  void Function()? onSettings;
  List<AudioRecording> recordings = const [];

  String? error;
  String? importError;
  bool importing = false;
  bool _importPreparing = false;
  bool get canImport =>
      initialized &&
      !busy &&
      !importing &&
      !_closing &&
      !_disposed &&
      !transcription.busy &&
      !snapshot.dictationBusy &&
      snapshot.completed == null &&
      snapshot.phase != CapturePhase.recording &&
      snapshot.phase != CapturePhase.preparing &&
      snapshot.phase != CapturePhase.finalizing;
  bool initialized = false;
  bool busy = false;
  Timer? _timer;
  bool _polling = false;
  bool _closing = false;
  bool _disposed = false;
  int _sourceRevision = 0;

  Future<void> initialize() async {
    if (_disposed) {
      return;
    }
    native.onQuit(_quit, onSettings: () => onSettings?.call());
    try {
      await native.configure(repository.working.path);
      if (_disposed) {
        return;
      }
      for (final String id in await repository.pending()) {
        if (_disposed) {
          return;
        }
        try {
          final AudioRecording recovered = await native.recover(id);
          if (_disposed) {
            return;
          }
          await repository.publish(recovered);
        } catch (failure) {
          error =
              'Не удалось восстановить запись $id: $failure. Исходные файлы сохранены.';
        }
      }
      if (_disposed) {
        return;
      }
      recordings = await repository.list();
      if (_disposed) {
        return;
      }
      await native.activate();
      if (_disposed) {
        return;
      }
      initialized = true;
      playback.startPolling();
    } catch (failure) {
      error = _failureMessage(failure);
    }
    if (_disposed) {
      return;
    }
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
    _notifyState();
  }

  Future<void> _poll() async {
    if (_polling || _closing || _disposed) {
      return;
    }
    _polling = true;
    final int revision = _sourceRevision;
    try {
      final RecordingSnapshot updated = await native.snapshot();
      if (_disposed || _closing || revision != _sourceRevision) {
        return;
      }
      final bool dictationChanged =
          snapshot.dictationBusy != updated.dictationBusy;
      snapshot = updated;
      capture.value = snapshot;
      if (dictationChanged) _notifyState();
      await playback.setBlocked(
        snapshot.dictationBusy ||
            snapshot.phase == CapturePhase.recording ||
            snapshot.phase == CapturePhase.preparing,
      );
      await _publishCompleted();
    } catch (failure) {
      final String message = _failureMessage(failure);
      if (error != message) {
        error = message;
        _notifyState();
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _publishCompleted() async {
    final AudioRecording? completed = snapshot.completed;
    if (completed == null) {
      return;
    }
    await repository.publish(completed);
    await native.acknowledge(completed.id);
    recordings = await repository.list();
    final AudioRecording? saved = recordings
        .where((AudioRecording item) => item.id == completed.id)
        .firstOrNull;
    if (saved != null && !_closing) {
      unawaited(select(saved));
    }
    _notifyState();
  }

  Future<void> toggle() => _perform(() async {
    if (snapshot.dictationBusy) return;
    if (snapshot.phase == CapturePhase.recording) {
      await native.stop();
    } else {
      await playback.setBlocked(true);
      await native.start();
    }
  });

  Future<void> setSourceEnabled(AudioSource source, bool enabled) {
    if (!initialized ||
        snapshot.phase == CapturePhase.preparing ||
        snapshot.phase == CapturePhase.finalizing ||
        snapshot.completed != null) {
      return Future<void>.value();
    }
    return _perform(() async {
      // Поздний ответ опроса не должен возвращать состояние до переключения.
      _sourceRevision++;
      final RecordingSnapshot updated = await native.setSourceEnabled(
        source,
        enabled,
      );
      _sourceRevision++;
      if (_disposed || _closing) return;
      snapshot = updated;
      capture.value = snapshot;
    });
  }

  Future<void> select(AudioRecording item) async {
    if (_disposed || _closing) {
      return;
    }
    final Future<void> preparation = playback.select(item);
    final Future<void> analysis = waveform.load(item);
    await Future.wait([preparation, analysis, transcription.load(item)]);
  }

  Future<AudioRecording?> importAudio() async {
    if (!canImport) return null;
    AudioRecording? added;
    await _perform(() async {
      importing = true;
      importError = null;
      _importPreparing = true;
      _notifyState();
      AudioRecording? prepared;
      try {
        prepared = await native.importAudio();
        _importPreparing = false;
        if (prepared == null || _closing || _disposed) return;
        await repository.publishImport(prepared);
        added = prepared;
        if (!_disposed) recordings = await repository.list();
      } catch (failure, stack) {
        _handleImportFailure(failure, stack);
      } finally {
        _importPreparing = false;
        try {
          if (prepared != null) {
            await native.finishAudioImport(prepared.id);
          } else {
            await native.cancelAudioImport();
          }
        } catch (failure, stack) {
          _handleImportFailure(failure, stack);
        }
        importing = false;
        _notifyState();
      }
    });
    return added;
  }

  void _handleImportFailure(Object failure, StackTrace stack) {
    if (_closing ||
        _disposed ||
        (failure is PlatformException && failure.code == 'cancelled')) {
      return;
    }
    if (!(failure is PlatformException && failure.code == 'audio_import')) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: failure,
          stack: stack,
          library: 'Veles',
          context: ErrorDescription('при добавлении аудио'),
        ),
      );
    }
    // Ошибка очистки не должна заменять исходную причину отказа.
    importError ??=
        failure is PlatformException && failure.code == 'audio_import'
        ? failure.message ?? 'Не удалось добавить аудио.'
        : 'Не удалось сохранить аудио в библиотеку. Повторите попытку.';
  }

  Future<void> togglePlayer(AudioRecording item) async {
    if (_disposed || _closing || busy) {
      return;
    }
    if (playback.expanded && playback.selected?.id == item.id) {
      await playback.collapse();
    } else {
      await select(item);
    }
  }

  Future<void> rename(AudioRecording item, String title) => _perform(() async {
    if (transcription.activeId == item.id) {
      throw StateError('Дождитесь завершения расшифровки этой записи.');
    }
    final bool restore = playback.expanded && playback.selected?.id == item.id;
    final int position = playback.positionMs.round();
    final bool resume = playback.playing;
    await playback.release(item.id);
    await waveform.clear(item.id);
    try {
      final AudioRecording updated = await repository.rename(item, title);
      if (restore && playback.selected == null) {
        await select(updated);
        await playback.seek(position.toDouble());
        if (resume && !playback.blocked && playback.error == null) {
          await playback.toggle();
        }
      }
    } finally {
      recordings = await repository.list();
    }
  });

  Future<void> delete(AudioRecording item) => _perform(() async {
    if (transcription.activeId == item.id) {
      throw StateError('Дождитесь завершения расшифровки этой записи.');
    }
    await playback.release(item.id);
    await waveform.forget(item.id);
    try {
      await repository.delete(item);
      await transcription.forget(item.id);
    } finally {
      recordings = await repository.list();
    }
  });

  Future<void> _perform(Future<void> Function() operation) async {
    if (busy || _closing || _disposed) {
      return;
    }
    busy = true;
    error = null;
    _notifyState();
    try {
      await operation();
    } catch (failure) {
      error = _failureMessage(failure);
    } finally {
      busy = false;
      await _poll();
      _notifyState();
    }
  }

  Future<void> _quit() async {
    _closing = true;
    _timer?.cancel();
    try {
      if (_importPreparing) await native.cancelAudioImport();
      while (_polling || busy) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      await transcription.close();
      await playback.pause();
      await waveform.cancel();
      await native.stop();
      snapshot = await native.snapshot();
      await _publishCompleted();
      await repository.store.close();
      await native.finishQuit();
    } catch (failure) {
      _closing = false;
      transcription.resume();
      error = _failureMessage(failure);
      _notifyState();
      _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
      rethrow;
    }
  }

  String _failureMessage(Object failure) => failure is PlatformException
      ? failure.message ?? 'Не удалось выполнить операцию записи.'
      : failure.toString();

  void _notifyState() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_importPreparing) {
      unawaited(
        native.cancelAudioImport().catchError((
          Object failure,
          StackTrace stack,
        ) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: failure,
              stack: stack,
              library: 'Veles',
              context: ErrorDescription('при отмене импорта аудио'),
            ),
          );
        }),
      );
    }
    native.onQuit(null);
    _timer?.cancel();
    playback.dispose();
    waveform.dispose();
    transcription.removeListener(_notifyState);
    transcription.dispose();
    capture.dispose();
    super.dispose();
  }
}
