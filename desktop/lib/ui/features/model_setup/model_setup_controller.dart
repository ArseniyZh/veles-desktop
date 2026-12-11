import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:veles_desktop/data/models/model_download.dart';
import 'package:veles_desktop/data/models/model_preparation_failure.dart';
import 'package:veles_desktop/data/models/model_preparation.dart';
import 'package:veles_desktop/data/services/recording/model_preparation_native.dart';

enum ModelSetupAction { check, prepare }

class ModelSetupController extends ChangeNotifier {
  ModelSetupController({
    required this.onReady,
    this.native = const ModelPreparationNative(),
  });
  static const Duration _pollInterval = Duration(milliseconds: 200);
  final ModelPreparationNative native;
  final Future<void> Function() onReady;
  ModelPreparation? snapshot;
  String? error;
  String? sourceError;
  bool busy = false;
  bool complete = false;
  ModelSetupAction action = ModelSetupAction.check;
  Timer? _timer;
  bool _polling = false;
  bool _disposed = false;
  int _generation = 0;
  Object? _progressFailure;

  Future<void> initialize() => _run(ModelSetupAction.check);
  Future<void> download() => _run(ModelSetupAction.prepare);
  Future<void> retry() => _run(action);
  Future<void> openSource(ModelDownload model) async {
    if (_disposed || busy) return;
    sourceError = null;
    try {
      await native.openSource(model.source);
    } catch (_) {
      sourceError = 'Не удалось открыть источник модели в браузере.';
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(ModelSetupAction requested) async {
    if (_disposed || busy || complete) return;
    busy = true;
    error = null;
    sourceError = null;
    _progressFailure = null;
    action = requested;
    final int generation = ++_generation;
    notifyListeners();
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll(generation)));
    try {
      final ModelPreparation result = requested == ModelSetupAction.check
          ? await native.check()
          : await native.prepare();
      if (_disposed || generation != _generation) return;
      if (_progressFailure case final Object failure) throw failure;
      _timer?.cancel();
      _generation++;
      snapshot = result;
      if (result.phase == ModelPreparationPhase.ready) {
        // Подтверждение приходит от завершившегося Core, а не от промежуточного события.
        action = ModelSetupAction.check;
        await onReady();
        if (_disposed) return;
        complete = true;
      } else if (result.phase != ModelPreparationPhase.required ||
          requested == ModelSetupAction.prepare) {
        throw const FormatException('Core не подтвердил готовность моделей.');
      }
    } catch (failure) {
      if (!_disposed) {
        final Object reason = _progressFailure ?? failure;
        error = switch (reason) {
          PlatformException() => ModelPreparationFailure.fromCode(
            reason.code,
          ).message,
          FormatException() => ModelPreparationFailure.invalidResponse.message,
          _ => ModelPreparationFailure.unknown.message,
        };
      }
    } finally {
      _timer?.cancel();
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _poll(int generation) async {
    if (_polling ||
        _disposed ||
        !busy ||
        generation != _generation ||
        _progressFailure != null) {
      return;
    }
    _polling = true;
    try {
      final ModelPreparation? value = await native.progress();
      if (!_disposed &&
          busy &&
          generation == _generation &&
          value != null &&
          value.phase != ModelPreparationPhase.ready &&
          value.phase != ModelPreparationPhase.required) {
        snapshot = value;
        notifyListeners();
      }
    } catch (failure) {
      if (!_disposed && busy && generation == _generation) {
        _progressFailure = failure;
        try {
          await native.cancel();
        } catch (cancelFailure, stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: cancelFailure,
              stack: stack,
              library: 'Veles',
              context: ErrorDescription('при отмене подготовки моделей'),
            ),
          );
        }
      }
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    super.dispose();
  }
}
