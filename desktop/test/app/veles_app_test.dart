import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:veles_desktop/app/veles_app.dart';

void main() {
  testWidgets('Корневое приложение запускается без ошибок', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const VelesApp(home: SizedBox.shrink()));

    expect(tester.takeException(), isNull);
  });
}
