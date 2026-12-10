import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';

class VelesTextField extends StatelessWidget {
  const VelesTextField({
    super.key,
    required this.label,
    this.controller,
    this.onChanged,
    this.hint,
    this.helperText,
    this.errorText,
    this.enabled = true,
    this.maxLines = 1,
  });

  final String label;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final String? hint;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final VelesMetrics metrics = VelesMetrics.of(context);
    final TextStyle textStyle = Theme.of(context).textTheme.bodyMedium!;
    final double lineHeight =
        MediaQuery.textScalerOf(context).scale(textStyle.fontSize!) *
        (textStyle.height ?? 1);
    // Ограничения InputDecoration включают текст под полем. Высоту самой
    // области ввода обеспечиваем полями вокруг строки с учётом её масштаба.
    final double verticalPadding = math.max(
      metrics.controlPaddingVertical,
      (metrics.controlHeight - lineHeight) / 2,
    );
    return TextField(
      controller: controller,
      onChanged: onChanged,
      enabled: enabled,
      maxLines: maxLines,
      style: textStyle,
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: hint,
        helperText: helperText,
        errorText: errorText,
        helperMaxLines: 4,
        errorMaxLines: 4,
        contentPadding: EdgeInsets.symmetric(
          horizontal: metrics.controlPaddingHorizontal,
          vertical: verticalPadding,
        ),
      ),
    );
  }
}
