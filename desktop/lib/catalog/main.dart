import 'package:flutter/widgets.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/catalog/catalog_page.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Настраиваем окно каталога после создания нативной оболочки.
  WidgetsBinding.instance.addPostFrameCallback((Duration _) {
    final Window? window = WindowManager.instance.getCurrent();
    if (window == null) {
      throw StateError('The desktop window is unavailable during startup.');
    }
    window.maximize();
    window.show();
  });
  runApp(const VelesApp(home: CatalogPage()));
}
