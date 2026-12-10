import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class VelesActivityIndicator extends StatelessWidget {
  const VelesActivityIndicator({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final double size = VelesMetrics.of(context).iconSize;
    final ThemeData theme = Theme.of(context);
    final Color indicatorColor =
        color ??
        theme.progressIndicatorTheme.color ??
        theme.colorScheme.primary;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: MediaQuery.disableAnimationsOf(context)
            ? Icon(Icons.hourglass_top, size: size, color: indicatorColor)
            : CircularProgressIndicator(color: indicatorColor),
      ),
    );
  }
}
