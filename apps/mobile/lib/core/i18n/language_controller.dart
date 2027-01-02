import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the chosen language (English, Hindi or Telugu) on this device.
class LanguageController {
  static const names = {'en': 'English', 'hi': 'हिन्दी', 'te': 'తెలుగు'};

  static final ValueNotifier<String> code = ValueNotifier<String>('en');

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('language');
      if (saved != null && names.containsKey(saved)) code.value = saved;
    } catch (_) {}
  }

  static Future<void> set(String value) async {
    code.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('language', value);
    } catch (_) {}
  }
}
