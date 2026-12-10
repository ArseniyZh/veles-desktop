import 'package:flutter/widgets.dart';
import 'package:veles_desktop/app/veles_app.dart';
import 'package:veles_desktop/catalog/catalog_page.dart';
import 'package:veles_desktop/data/services/desktop_window.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initializeDesktopWindow();
  runApp(const VelesApp(home: CatalogPage()));
}
