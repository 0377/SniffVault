import 'package:material_ui/material_ui.dart';

/// Brand palette from `assets/branding/app_icon.svg`.
abstract final class AppColors {
  static const brandDeep = Color(0xFF2B1F5E);
  static const brandMid = Color(0xFF4C35A8);
  static const brandBright = Color(0xFF7B5CF6);
  static const brandAccent = Color(0xFFBBA7FF);
  static const brandMuted = Color(0xFFC4B5FD);
  static const brandLavender = Color(0xFFD9D2FF);
  static const brandLavenderLight = Color(0xFFDDD6FE);
  static const brandSurface = Color(0xFFF8F7FF);
  static const brandInk = Color(0xFF1A1240);
  static const brandNight = Color(0xFF101115);
}

abstract final class AppTheme {
  static const ColorScheme darkColorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.brandAccent,
    onPrimary: AppColors.brandInk,
    primaryContainer: AppColors.brandMid,
    onPrimaryContainer: AppColors.brandLavender,
    secondary: AppColors.brandMuted,
    onSecondary: AppColors.brandInk,
    secondaryContainer: AppColors.brandDeep,
    onSecondaryContainer: AppColors.brandLavender,
    tertiary: AppColors.brandBright,
    onTertiary: AppColors.brandSurface,
    tertiaryContainer: AppColors.brandMid,
    onTertiaryContainer: AppColors.brandLavenderLight,
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    surface: AppColors.brandNight,
    onSurface: Color(0xFFF6F6FA),
    surfaceContainerLow: Color(0xff16171c),
    surfaceContainer: Color(0xff1b1c22),
    surfaceContainerHigh: Color(0xff24252e),
    surfaceContainerHighest: Color(0xff30313b),
    onSurfaceVariant: Color(0xffa3a5b1),
    outline: Color(0x50ffffff),
    outlineVariant: Color(0x14ffffff),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: AppColors.brandSurface,
    onInverseSurface: AppColors.brandInk,
    inversePrimary: AppColors.brandMid,
    surfaceTint: AppColors.brandAccent,
  );

  static final ThemeData dark = _buildTheme(darkColorScheme);

  static ThemeData _buildTheme(ColorScheme colorScheme) {
    final shape = RoundedRectangleBorder(borderRadius: Cinema.button);
    final border = OutlineInputBorder(
      borderRadius: Cinema.button,
      borderSide: BorderSide(color: colorScheme.outlineVariant),
    );
    return ThemeData(
      visualDensity: VisualDensity.standard,
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: colorScheme.onSurface),
      ),
      fontFamilyFallback: const [
        'Noto Sans SC',
        'PingFang SC',
        'Microsoft YaHei',
      ],
      hoverColor: colorScheme.primary.withValues(alpha: .08),
      focusColor: colorScheme.primary.withValues(alpha: .24),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainer,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: colorScheme.primary),
        ),
        helperMaxLines: 4,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainer,
        shape: shape,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surfaceContainerHigh,
        shape: shape,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(44, 44),
        ),
      ),

      colorScheme: colorScheme,
      useMaterial3: true,
      scaffoldBackgroundColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: Cinema.heading(
          false,
        ).copyWith(color: colorScheme.onSurface),
        scrolledUnderElevation: 0,
        surfaceTintColor: colorScheme.primary,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        indicatorColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        indicatorColor: Colors.transparent,
        selectedIconTheme: IconThemeData(color: colorScheme.primary),
        unselectedIconTheme: IconThemeData(color: colorScheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      dividerTheme: DividerThemeData(color: colorScheme.outlineVariant),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(44, 44),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
        ),
      ),
    );
  }
}

abstract final class Cinema {
  static const desktop = 1000.0;
  static const gutter = 42.0;
  static const inset = 18.0;
  static final button = BorderRadius.circular(11);
  static final poster = BorderRadius.circular(12);
  static final banner = BorderRadius.circular(20);
  static const accent = Color(0xffbba7ff);
  static const selected = Color(0x24a18af6);
  static const hover = 150, press = 100, fade = 200, enter = 300, leave = 230;
  static Duration motion(BuildContext c, [int ms = fade]) =>
      Duration(milliseconds: MediaQuery.disableAnimationsOf(c) ? 0 : ms);
  static TextStyle heading(bool wide) => TextStyle(
    fontSize: wide ? 29 : 25,
    fontWeight: FontWeight.w800,
    height: 1.25,
  );
  static TextStyle section(bool wide) =>
      TextStyle(fontSize: wide ? 22 : 18.5, fontWeight: FontWeight.w700);
  static TextStyle title(double size) => TextStyle(
    fontFamily: 'Noto Serif SC',
    fontFamilyFallback: const ['Songti SC', 'SimSun', 'serif'],
    fontWeight: FontWeight.w800,
    color: Colors.white,
    fontSize: size,
    height: 1.24,
    letterSpacing: size * .08,
  );
}

extension CinemaContext on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get desktop => MediaQuery.sizeOf(this).width >= Cinema.desktop;
}

class PressFeedback extends StatefulWidget {
  const PressFeedback({super.key, required this.child, this.zoom = false});
  final Widget child;
  final bool zoom;
  @override
  State<PressFeedback> createState() => _PressFeedbackState();
}

class _PressFeedbackState extends State<PressFeedback> {
  bool down = false, over = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: widget.zoom ? (_) => setState(() => over = true) : null,
    onExit: (_) {
      if (down || over) {
        setState(() {
          down = false;
          over = false;
        });
      }
    },
    child: Listener(
      onPointerDown: (_) => setState(() => down = true),
      onPointerUp: (_) => setState(() => down = false),
      onPointerCancel: (_) => setState(() => down = false),
      child: AnimatedScale(
        scale: down
            ? 0.97
            : over
            ? 1.025
            : 1,
        duration: Cinema.motion(context, down ? Cinema.press : Cinema.fade),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    ),
  );
}
