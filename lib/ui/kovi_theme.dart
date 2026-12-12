/// Giao diện chung của KoVi Talk: màu, chữ, khoảng cách, kiểu nút / thẻ.
///
/// Mọi màn hình lấy màu từ Theme (colorScheme + [KoviColors]) – không gõ mã màu trong từng màn hình,
/// để chế độ sáng và tối đều đọc rõ.
library;

import 'package:flutter/material.dart';

/// Khoảng cách theo nhịp 4/8.
abstract final class Gap {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Bo góc dùng chung.
abstract final class Radii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double pill = 999;
}

/// Màu báo trạng thái (thành công / cảnh báo / thông tin) cho cả chế độ sáng và tối.
@immutable
class KoviColors extends ThemeExtension<KoviColors> {
  final Color success;
  final Color onSuccessContainer;
  final Color successContainer;
  final Color warning;
  final Color onWarningContainer;
  final Color warningContainer;
  final Color info;
  final Color onInfoContainer;
  final Color infoContainer;

  const KoviColors({
    required this.success,
    required this.onSuccessContainer,
    required this.successContainer,
    required this.warning,
    required this.onWarningContainer,
    required this.warningContainer,
    required this.info,
    required this.onInfoContainer,
    required this.infoContainer,
  });

  static const light = KoviColors(
    success: Color(0xFF15803D),
    onSuccessContainer: Color(0xFF14532D),
    successContainer: Color(0xFFDCFCE7),
    warning: Color(0xFFB45309),
    onWarningContainer: Color(0xFF78350F),
    warningContainer: Color(0xFFFEF3C7),
    info: Color(0xFF1D4ED8),
    onInfoContainer: Color(0xFF1E3A8A),
    infoContainer: Color(0xFFDBEAFE),
  );

  static const dark = KoviColors(
    success: Color(0xFF4ADE80),
    onSuccessContainer: Color(0xFFDCFCE7),
    successContainer: Color(0xFF14532D),
    warning: Color(0xFFFBBF24),
    onWarningContainer: Color(0xFFFEF3C7),
    warningContainer: Color(0xFF5B3A0A),
    info: Color(0xFF93C5FD),
    onInfoContainer: Color(0xFFDBEAFE),
    infoContainer: Color(0xFF1E3A8A),
  );

  static KoviColors of(BuildContext context) => Theme.of(context).extension<KoviColors>() ?? light;

  @override
  KoviColors copyWith() => this;

  @override
  KoviColors lerp(ThemeExtension<KoviColors>? other, double t) {
    if (other is! KoviColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return KoviColors(
      success: l(success, other.success),
      onSuccessContainer: l(onSuccessContainer, other.onSuccessContainer),
      successContainer: l(successContainer, other.successContainer),
      warning: l(warning, other.warning),
      onWarningContainer: l(onWarningContainer, other.onWarningContainer),
      warningContainer: l(warningContainer, other.warningContainer),
      info: l(info, other.info),
      onInfoContainer: l(onInfoContainer, other.onInfoContainer),
      infoContainer: l(infoContainer, other.infoContainer),
    );
  }
}

/// Màu chủ đạo: xanh dương (tin cậy, giao tiếp) + xanh ngọc phụ. Đỏ chỉ dùng cho lỗi / Kết thúc.
const Color _brandBlue = Color(0xFF2563EB);
const Color _brandCyan = Color(0xFF0891B2);

ThemeData koviTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: _brandBlue, brightness: brightness);
  final scheme = dark
      ? base
      : base.copyWith(
          primary: _brandBlue,
          onPrimary: Colors.white,
          secondary: _brandCyan,
          onSecondary: Colors.white,
          error: const Color(0xFFDC2626),
          onError: Colors.white,
          surface: const Color(0xFFF8FAFC),
          onSurface: const Color(0xFF0F172A),
          onSurfaceVariant: const Color(0xFF475569),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: const Color(0xFFF1F5F9),
          surfaceContainerHigh: const Color(0xFFE9EEF5),
          surfaceContainerHighest: const Color(0xFFE2E8F0),
          outlineVariant: const Color(0xFFE2E8F0),
        );

  final shapeMd = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md));
  const minTap = Size(48, 48);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [dark ? KoviColors.dark : KoviColors.light],
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.lg),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: minTap,
        shape: shapeMd,
        padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.md),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: minTap,
        shape: shapeMd,
        padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.md),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: minTap,
        shape: shapeMd,
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? scheme.surfaceContainerHigh : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.5)),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: 14),
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    listTileTheme: const ListTileThemeData(minVerticalPadding: Gap.md),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: Gap.xl),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: minTap,
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
        textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
      ),
    ),
    chipTheme: ChipThemeData(
      selectedColor: scheme.primaryContainer,
      labelStyle: TextStyle(fontSize: 14.5, color: scheme.onSurface),
    ),
  );
}
