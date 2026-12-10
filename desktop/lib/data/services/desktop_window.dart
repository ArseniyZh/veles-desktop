import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

void initializeDesktopWindow() {
  // Настраиваем окно после первого кадра, когда нативная оболочка уже создана.
  WidgetsBinding.instance.addPostFrameCallback((Duration _) {
    final Window? window = WindowManager.instance.getCurrent();
    if (window == null) {
      throw StateError('The desktop window is unavailable during startup.');
    }

    window.maximize();
    window.show();
  });
}
