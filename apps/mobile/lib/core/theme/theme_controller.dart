import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeMode { system, light, dark }

/// Remembers Light, Dark or "match my phone" on this device.
class ThemeController {
  static final ValueNotifier<AppThemeMode> mode =
      ValueNotifier<AppThemeMode>(AppThemeMode.system);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('theme_mode');
      mode.value = AppThemeMode.values
          .firstWhere((m) => m.name == saved, orElse: () => AppThemeMode.system);
    } catch (_) {}
  }

  static Future<void> set(AppThemeMode value) async {
    mode.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('theme_mode', value.name);
    } catch (_) {}
  }

  static bool isDark(Brightness system) {
    switch (mode.value) {
      case AppThemeMode.light:
        return false;
      case AppThemeMode.dark:
        return true;
      case AppThemeMode.system:
        return system == Brightness.dark;
    }
  }
}
