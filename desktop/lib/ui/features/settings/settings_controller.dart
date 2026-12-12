import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:veles_desktop/data/models/dictation_settings.dart';
import 'package:veles_desktop/data/services/recording/dictation_native.dart';

class SettingsController extends ChangeNotifier {
  SettingsController({this.native = const DictationNative()});
  final DictationNative native;
  DictationSettings? settings;
  String? error;
  bool busy = false;
  bool _polling = false;
  bool _disposed = false;
  int _revision = 0;
  Timer? _timer;

  Future<void> initialize() async {
    await refresh();
    if (_disposed) return;
    _timer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(refresh()),
    );
  }

  Future<void> refresh() async {
    if (_disposed || busy || _polling) return;
    _polling = true;
    final int revision = _revision;
    try {
      final DictationSettings value = await native.read();
      if (!_disposed &&
          revision == _revision &&
          (settings != value || error != null)) {
        settings = value;
        error = null;
        notifyListeners();
      }
    } catch (failure, stack) {
      if (!_disposed && revision == _revision) _report(failure, stack);
    } finally {
      _polling = false;
    }
  }

  Future<void> setEnabled(bool enabled) =>
      _perform(() => native.setEnabled(enabled));
  Future<void> resetShortcut() => _perform(native.resetShortcut);
  Future<void> requestInput() => _perform(native.requestInput);
  Future<void> requestMicrophone() => _perform(native.requestMicrophone);

  Future<void> _perform(Future<DictationSettings> Function() operation) async {
    if (_disposed || busy) return;
    _revision++;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final DictationSettings value = await operation();
      if (!_disposed) settings = value;
    } catch (failure, stack) {
      if (!_disposed) _report(failure, stack);
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _report(Object failure, StackTrace stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: failure,
        stack: stack,
        library: 'Veles settings',
        context: ErrorDescription('при обновлении настроек голосового ввода'),
      ),
    );
    error = 'Не удалось обновить настройки. Повторите попытку.';
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    _timer?.cancel();
    super.dispose();
  }
}
