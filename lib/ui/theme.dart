/// 设计令牌与主题
///
/// 颜色、圆角、阴影与 UI 原型（蓝牙手机APP_V1.2 原型）的 CSS 变量一一对应，
/// 改配色只需改这里，页面不出现硬编码色值（除少量中性灰）。
library;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  static const Color pageBg = Color(0xFFF6F7F9);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surface2 = Color(0xFFF8F9FB);
  static const Color surface3 = Color(0xFFEEF1F5);

  static const Color ink1 = Color(0xFF101828);
  static const Color ink2 = Color(0xFF475467);
  static const Color ink3 = Color(0xFF8B95A7);

  static const Color line = Color(0xFFEAECF0);
  static const Color line2 = Color(0xFFF2F4F7);

  static const Color brand = Color(0xFF2A62F5);
  static const Color brand600 = Color(0xFF1F4FE0);
  static const Color brandTint = Color(0xFFEEF3FF);
  static const Color brandTint2 = Color(0xFFDFE8FF);

  static const Color ok = Color(0xFF0E9F6E);
  static const Color okTint = Color(0xFFE7F8F1);
  static const Color warn = Color(0xFFE8830C);
  static const Color warnTint = Color(0xFFFFF4E5);
  static const Color danger = Color(0xFFE5484D);
  static const Color dangerTint = Color(0xFFFEECEC);
  static const Color info = Color(0xFF0E8FA8);
  static const Color infoTint = Color(0xFFE6F6FA);
  static const Color gray = Color(0xFF98A2B3);
  static const Color grayTint = Color(0xFFF2F4F7);
}

class AppRadius {
  AppRadius._();
  static const double xs = 8;
  static const double sm = 10;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
}

class AppTheme {
  AppTheme._();

  static const List<BoxShadow> shadow1 = <BoxShadow>[
    BoxShadow(color: Color(0x0A101828), blurRadius: 3, offset: Offset(0, 1)),
    BoxShadow(color: Color(0x08101828), blurRadius: 2, offset: Offset(0, 1)),
  ];

  static const List<BoxShadow> shadow2 = <BoxShadow>[
    BoxShadow(color: Color(0x0D101828), blurRadius: 16, offset: Offset(0, 6)),
  ];

  static ThemeData light() {
    final base = ThemeData.light(useMaterial3: true);
    const scheme = ColorScheme.light(
      primary: AppColors.brand,
      onPrimary: Colors.white,
      secondary: AppColors.brand600,
      surface: AppColors.surface,
      onSurface: AppColors.ink1,
      error: AppColors.danger,
      onError: Colors.white,
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.pageBg,
      dividerColor: AppColors.line,
      splashFactory: InkSparkle.splashFactory,
      textTheme: base.textTheme.apply(
        bodyColor: AppColors.ink1,
        displayColor: AppColors.ink1,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.pageBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        foregroundColor: AppColors.ink1,
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: AppColors.ink1,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.brand,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle:
              const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ink1,
          minimumSize: const Size.fromHeight(46),
          side: const BorderSide(color: AppColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle:
              const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.brand,
          textStyle:
              const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.ink1,
        contentTextStyle: TextStyle(color: Colors.white, fontSize: 13),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        hintStyle: const TextStyle(color: AppColors.ink3, fontSize: 13.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.brand, width: 1.4),
        ),
      ),
    );
  }
}

/// 常用文本样式
class AppText {
  AppText._();

  static const TextStyle pageTitle = TextStyle(
      fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink1);
  static const TextStyle pageSub =
      TextStyle(fontSize: 12.5, color: AppColors.ink3, height: 1.55);
  static const TextStyle section = TextStyle(
      fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.ink2);
  static const TextStyle body =
      TextStyle(fontSize: 13.5, color: AppColors.ink1, height: 1.5);
  static const TextStyle meta =
      TextStyle(fontSize: 11.5, color: AppColors.ink3, height: 1.4);
  static const TextStyle mono = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: <String>['Menlo', 'Consolas', 'Roboto Mono'],
    fontSize: 11.5,
    color: AppColors.ink2,
  );
}
