import 'package:material_ui/material_ui.dart';

/// Motion tokens distilled from Apple WWDC "Designing Fluid Interfaces"
/// and Emil Kowalski's design-engineering craft.
class AirdraftMotion {
  static const Cubic easeOut = Cubic(0.23, 1.0, 0.32, 1.0);
  static const Cubic easeInOut = Cubic(0.77, 0.0, 0.175, 1.0);
  static const Cubic easeDrawer = Cubic(0.32, 0.72, 0.0, 1.0);

  static const Duration press = Duration(milliseconds: 120);
  static const Duration uiFast = Duration(milliseconds: 180);
  static const Duration uiStandard = Duration(milliseconds: 240);
  static const Duration sheet = Duration(milliseconds: 340);

  /// Critically damped spring (no overshoot) — Apple default for non-momentum UI.
  static final SpringDescription defaultSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 340.0,
    ratio: 1.0,
  );

  /// Slightly underdamped spring — reserved exclusively for momentum gestures.
  static final SpringDescription momentumSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 400.0,
    ratio: 0.84,
  );
}

class AirdraftColors extends ThemeExtension<AirdraftColors> {
  const AirdraftColors({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.hairline,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.connected,
    required this.accent,
    required this.warning,
    required this.danger,
    required this.chromeFill,
    required this.chromeHighlight,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color hairline;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkTertiary;
  final Color connected;
  final Color accent;
  final Color warning;
  final Color danger;
  final Color chromeFill;
  final Color chromeHighlight;

  static const light = AirdraftColors(
    canvas: Color(0xFFF5F5F7),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFAFAFC),
    hairline: Color(0x14000000),
    inkPrimary: Color(0xFF111113),
    inkSecondary: Color(0xFF636369),
    inkTertiary: Color(0xFF8E8E93),
    connected: Color(0xFF16A34A),
    accent: Color(0xFF007AFF),
    warning: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    chromeFill: Color(0xC7FFFFFF),
    chromeHighlight: Color(0x99FFFFFF),
  );

  static const dark = AirdraftColors(
    canvas: Color(0xFF09090B),
    surface: Color(0xFF141417),
    surfaceElevated: Color(0xFF1C1C20),
    hairline: Color(0x18FFFFFF),
    inkPrimary: Color(0xFFF5F5F7),
    inkSecondary: Color(0xFF98989F),
    inkTertiary: Color(0xFF636369),
    connected: Color(0xFF30D158),
    accent: Color(0xFF0A84FF),
    warning: Color(0xFFFF9F0A),
    danger: Color(0xFFFF453A),
    chromeFill: Color(0xB818181C),
    chromeHighlight: Color(0x24FFFFFF),
  );

  @override
  AirdraftColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? hairline,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? connected,
    Color? accent,
    Color? warning,
    Color? danger,
    Color? chromeFill,
    Color? chromeHighlight,
  }) {
    return AirdraftColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      hairline: hairline ?? this.hairline,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkTertiary: inkTertiary ?? this.inkTertiary,
      connected: connected ?? this.connected,
      accent: accent ?? this.accent,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      chromeFill: chromeFill ?? this.chromeFill,
      chromeHighlight: chromeHighlight ?? this.chromeHighlight,
    );
  }

  @override
  AirdraftColors lerp(ThemeExtension<AirdraftColors>? other, double t) {
    if (other is! AirdraftColors) return this;
    return AirdraftColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkTertiary: Color.lerp(inkTertiary, other.inkTertiary, t)!,
      connected: Color.lerp(connected, other.connected, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      chromeFill: Color.lerp(chromeFill, other.chromeFill, t)!,
      chromeHighlight: Color.lerp(chromeHighlight, other.chromeHighlight, t)!,
    );
  }
}

class AirdraftTheme {
  static ThemeData build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? AirdraftColors.dark : AirdraftColors.light;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: palette.canvas,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      colorScheme: ColorScheme.fromSeed(
        seedColor: palette.accent,
        brightness: brightness,
        surface: palette.surface,
      ),
      extensions: [palette],
      textTheme: TextTheme(
        // Optical display sizing: negative tracking, tight leading
        headlineMedium: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.7,
          height: 1.12,
          color: palette.inkPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          height: 1.2,
          color: palette.inkPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.3,
          color: palette.inkPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          letterSpacing: -0.05,
          height: 1.45,
          color: palette.inkSecondary,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.15,
          height: 1.2,
          color: palette.inkTertiary,
        ),
      ),
    );
  }
}

extension AirdraftThemeContext on BuildContext {
  AirdraftColors get colors => Theme.of(this).extension<AirdraftColors>()!;
}
