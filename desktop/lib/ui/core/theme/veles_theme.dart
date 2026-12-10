import 'package:material_ui/material_ui.dart';
import 'package:veles_desktop/ui/core/theme/veles_metrics.dart';
import 'package:veles_desktop/ui/core/theme/veles_status_colors.dart';

abstract final class VelesTheme {
  static ThemeData dark() => create(
    colors: const ColorScheme.dark(
      primary: Color(0xFFE0E0E0),
      onPrimary: Color(0xFF181818),
      secondary: Color(0xFFBDBDBD),
      onSecondary: Color(0xFF202020),
      surface: Color(0xFF101010),
      surfaceContainerLowest: Color(0xFF131313),
      surfaceContainerLow: Color(0xFF1B1B1B),
      surfaceContainer: Color(0xFF262626),
      surfaceContainerHigh: Color(0xFF303030),
      onSurface: Color(0xFFE2E2E2),
      onSurfaceVariant: Color(0xFFACACAC),
      outline: Color(0xFF707070),
      outlineVariant: Color(0xFF2D2D2D),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF4D1212),
    ),
    statusColors: const VelesStatusColors(
      success: Color(0xFF9DDBC2),
      warning: Color(0xFFF0CB83),
      info: Color(0xFFB6C5FF),
    ),
  );

  static ThemeData create({
    required ColorScheme colors,
    required VelesStatusColors statusColors,
    VelesMetrics metrics = const VelesMetrics(),
    TextTheme? typography,
  }) {
    final TextTheme text =
        const TextTheme(
              headlineMedium: TextStyle(
                fontSize: 20,
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
              titleLarge: TextStyle(
                fontSize: 18,
                height: 4 / 3,
                fontWeight: FontWeight.w600,
              ),
              titleMedium: TextStyle(
                fontSize: 14,
                height: 10 / 7,
                fontWeight: FontWeight.w600,
              ),
              bodyLarge: TextStyle(fontSize: 16, height: 1.5),
              bodyMedium: TextStyle(fontSize: 14, height: 10 / 7),
              bodySmall: TextStyle(fontSize: 12, height: 4 / 3),
              labelLarge: TextStyle(
                fontSize: 14,
                height: 10 / 7,
                fontWeight: FontWeight.w600,
              ),
            )
            .merge(typography)
            .apply(bodyColor: colors.onSurface, displayColor: colors.onSurface);
    final RoundedRectangleBorder shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(metrics.radius),
    );
    final EdgeInsets padding = EdgeInsets.symmetric(
      horizontal: metrics.controlPaddingHorizontal,
      vertical: metrics.controlPaddingVertical,
    );
    OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(metrics.radius),
      borderSide: BorderSide(color: color),
    );

    return ThemeData(
      // Desktop-контролы получают размеры из метрик без скрытых полей Material.
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      canvasColor: colors.surface,
      textTheme: text,
      extensions: [metrics, statusColors],
      iconTheme: IconThemeData(size: metrics.iconSize, color: colors.onSurface),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.surfaceContainerHigh,
          disabledForegroundColor: colors.onSurfaceVariant,
          minimumSize: Size(0, metrics.controlHeight),
          padding: padding,
          shape: shape,
          textStyle: text.labelLarge,
          animationDuration: metrics.motion,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          disabledForegroundColor: colors.onSurfaceVariant,
          side: BorderSide(color: colors.outline),
          minimumSize: Size(0, metrics.controlHeight),
          padding: padding,
          shape: shape,
          textStyle: text.labelLarge,
          animationDuration: metrics.motion,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          iconSize: metrics.iconSize,
          foregroundColor: colors.onSurface,
          disabledForegroundColor: colors.onSurfaceVariant,
          minimumSize: Size(0, metrics.controlHeight),
          padding: padding,
          shape: shape,
          textStyle: text.labelLarge,
          animationDuration: metrics.motion,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colors.onSurface,
          backgroundColor: colors.surfaceContainer,
          disabledForegroundColor: colors.onSurfaceVariant,
          disabledBackgroundColor: colors.surfaceContainerLow,
          minimumSize: Size.square(metrics.controlHeight),
          iconSize: metrics.iconSize,
          padding: EdgeInsets.all(metrics.controlPaddingVertical),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: shape,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        isDense: true,
        constraints: BoxConstraints(minHeight: metrics.controlHeight),
        filled: true,
        fillColor: colors.surfaceContainer,
        labelStyle: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        hintStyle: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        helperStyle: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        errorStyle: text.bodySmall?.copyWith(color: colors.error),
        errorMaxLines: 5,
        helperMaxLines: 5,
        contentPadding: padding,
        border: inputBorder(colors.outline),
        enabledBorder: inputBorder(colors.outline),
        disabledBorder: inputBorder(colors.outlineVariant),
        focusedBorder: inputBorder(colors.primary),
        errorBorder: inputBorder(colors.error),
        focusedErrorBorder: inputBorder(colors.error),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.primary,
        circularTrackColor: colors.surfaceContainerHigh,
        strokeWidth: 2,
      ),
      dividerColor: colors.outlineVariant,
    );
  }
}
