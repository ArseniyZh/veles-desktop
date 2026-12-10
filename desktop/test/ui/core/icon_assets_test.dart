import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Шрифт пиктограмм включён в ресурсы приложения', () async {
    final ByteData font = await rootBundle.load(
      'fonts/MaterialIcons-Regular.otf',
    );
    expect(font.lengthInBytes, greaterThan(0));
  });
}
