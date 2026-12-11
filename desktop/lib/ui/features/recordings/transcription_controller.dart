import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/audio_recording.dart';
import 'package:veles_desktop/data/models/recording_transcript.dart';
import 'package:veles_desktop/data/models/transcript_segment.dart';
import 'package:veles_desktop/data/models/transcript_format.dart';
import 'package:veles_desktop/data/repositories/recordings_repository.dart';
import 'package:veles_desktop/data/services/recording/transcription_native.dart';

enum TranscriptionPhase { idle, preparing, diarizing, recognizing, saving }

class TranscriptionController extends ChangeNotifier {
  TranscriptionController(
    this.repository, {
    this.native = const TranscriptionNative(),
    this._canStart,
  });
  final RecordingsRepository repository;
  final TranscriptionNative native;
  final bool Function()? _canStart;
  final Map<String, RecordingTranscript?> _results = {};
  final Map<String, String> _errors = {};
  final Map<String, Future<void>> _loads = {};
  Future<void> _work = Future<void>.value();
  Future<void>? _closingWork;
  bool _disposed = false;
  bool _closing = false;
  bool _nativePending = false;
  String? activeId;
  TranscriptionPhase phase = TranscriptionPhase.idle;
  bool get busy => activeId != null;
  bool get canRequest =>
      !busy && !_closing && !_disposed && (_canStart?.call() ?? true);
  RecordingTranscript? result(String id) => _results[id];
  String? error(String id) => _errors[id];
  bool loading(String id) => _loads.containsKey(id);

  Future<void> load(AudioRecording item) {
    if (_closing || _disposed || activeId == item.id) {
      return Future<void>.value();
    }
    final Future<void>? pending = _loads[item.id];
    if (pending != null) return pending;
    final Future<void> reading = _load(item);
    _loads[item.id] = reading;
    _notify();
    return reading;
  }

  Future<void> _load(AudioRecording item) async {
    try {
      _results[item.id] = await repository.transcript(item);
      _errors.remove(item.id);
    } catch (failure) {
      _results[item.id] = null;
      _errors[item.id] = _message(failure);
    } finally {
      unawaited(_loads.remove(item.id));
      _notify();
    }
  }

  Future<void> request(
    AudioRecording item, {
    TranscriptFormat format = TranscriptFormat.speakers,
  }) {
    if (!canRequest) return Future<void>.value();
    activeId = item.id;
    phase = TranscriptionPhase.preparing;
    _errors.remove(item.id);
    _work = _perform(item, format);
    _notify();
    return _work;
  }

  Future<void> _perform(AudioRecording item, TranscriptFormat format) async {
    try {
      await _loads[item.id];
      if (_closing) return;
      RecordingTranscript? saved = await repository.transcript(item);
      if (_closing) return;
      _results[item.id] = saved;
      if (saved == null) {
        final ({String path, String sha256}) source = await repository
            .transcriptionSource(item);
        if (_closing) return;
        _nativePending = true;
        await native.prepare(source.path);
        if (_closing) return;
        phase = TranscriptionPhase.diarizing;
        _notify();
        final List<TranscriptSegment> segments = await _recognize();
        if (_closing) return;
        saved = RecordingTranscript(
          recordingId: item.id,
          audioSha256: source.sha256,
          segments: segments,
        );
        phase = TranscriptionPhase.saving;
        _notify();
        await repository.saveTranscript(saved, format: format);
      }
      _results[item.id] = saved;
      if (!_closing && saved.hasSpeech) {
        final String path = await repository.transcriptPath(
          item,
          format: format,
        );
        if (!_closing) await native.reveal(path);
      }
    } catch (failure) {
      if (!_closing) _errors[item.id] = _message(failure);
    } finally {
      if (_nativePending) {
        try {
          await native.cleanup();
          _nativePending = false;
        } catch (failure) {
          final String cleanup =
              'Не удалось очистить временные файлы: ${_message(failure)}';
          final String? original = _errors[item.id];
          _errors[item.id] = original == null ? cleanup : '$original\n$cleanup';
        }
      }
      activeId = null;
      phase = TranscriptionPhase.idle;
      _notify();
    }
  }

  Future<List<TranscriptSegment>> _recognize() async {
    bool finished = false;
    late final List<TranscriptSegment> segments;
    final Future<void> work = native
        .transcribe()
        .then<void>((List<TranscriptSegment> result) {
          segments = result;
        })
        .whenComplete(() {
          finished = true;
        });
    final Future<void> updates = () async {
      while (!finished && !_closing) {
        final TranscriptionStage? stage = await native.progress();
        if (stage != null && !finished && !_closing) {
          phase = switch (stage) {
            TranscriptionStage.preparing => TranscriptionPhase.preparing,
            TranscriptionStage.diarizing => TranscriptionPhase.diarizing,
            TranscriptionStage.recognizing => TranscriptionPhase.recognizing,
          };
          _notify();
        }
        if (!finished && !_closing) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    }();
    try {
      // Ошибка прогресса сразу передаётся владельцу: cleanup отменяет Core и ждёт его завершения.
      await Future.wait<void>([work, updates], eagerError: true);
      return segments;
    } finally {
      finished = true;
    }
  }

  Future<void> forget(String id) async {
    await _loads[id];
    _results.remove(id);
    _errors.remove(id);
    _notify();
  }

  Future<void> close() => _closingWork ??= _close();
  Future<void> _close() async {
    _closing = true;
    try {
      if (_nativePending) {
        await native.cleanup();
        _nativePending = false;
      }
    } finally {
      await _work;
      await Future.wait(_loads.values.toList());
    }
  }

  void resume() {
    _closing = false;
    _closingWork = null;
  }

  String _message(Object failure) => failure is PlatformException
      ? failure.message ?? 'Не удалось получить расшифровку.'
      : failure.toString();
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // Future хранится владельцем, ошибка освобождения ресурсов наблюдаема.
    unawaited(
      close().catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'Veles transcription',
          ),
        );
      }),
    );
    super.dispose();
  }
}
