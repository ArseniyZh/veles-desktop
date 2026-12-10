import 'package:material_ui/material_ui.dart';

@immutable
class VelesStatusColors extends ThemeExtension<VelesStatusColors> {
  const VelesStatusColors({
    required this.success,
    required this.warning,
    required this.info,
  });

  final Color success;
  final Color warning;
  final Color info;

  static VelesStatusColors of(BuildContext context) {
    final VelesStatusColors? colors = Theme.of(context)
        .extension<VelesStatusColors>();
    if (colors == null) {
      throw FlutterError('Для состояний Veles требуется тема VelesTheme.');
    }
    return colors;
  }

  @override
  VelesStatusColors copyWith({Color? success, Color? warning, Color? info}) =>
      VelesStatusColors(
        success: success ?? this.success,
        warning: warning ?? this.warning,
        info: info ?? this.info,
      );

  @override
  VelesStatusColors lerp(VelesStatusColors? other, double t) {
    if (other == null) return this;
    return VelesStatusColors(
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      info: Color.lerp(info, other.info, t)!,
    );
  }
}
