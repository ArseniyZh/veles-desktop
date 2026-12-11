import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_theme.dart';

class VelesApp extends StatelessWidget {
  const VelesApp({super.key, this.theme, required this.home});

  final ThemeData? theme;
  final Widget home;

  @override
  Widget build(BuildContext context) {
    final ThemeData appTheme = theme ?? VelesTheme.dark();
    return TooltipVisibility(
      visible: false,
      child: MaterialApp(
        title: 'Veles',
        theme: appTheme,
        darkTheme: appTheme,
        themeMode: ThemeMode.dark,
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: home),
      ),
    );
  }
}
