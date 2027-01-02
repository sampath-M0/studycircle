import 'package:flutter/material.dart';

/// The StudyCircle palette. [dark] is switched by the theme controller.
class AppColors {
  static bool dark = false;

  static const wine = Color(0xFF660033);
  static const pink = Color(0xFFE673AC);
  static const green = Color(0xFF469110);
  static const forest = Color(0xFF00520A);
  static const cream = Color(0xFFF7E6CA);
  static const sand = Color(0xFFE8D59E);
  static const rose = Color(0xFFD9BBB0);
  static const taupe = Color(0xFFAD9C8E);

  static Color _pick(Color light, Color night) => dark ? night : light;

  static Color get ink => _pick(wine, cream);
  static Color get muted => _pick(forest, taupe);
  static Color get accent => _pick(wine, pink);
  static Color get onAccent => _pick(cream, const Color(0xFF17131A));
  static Color get accentDark => _pick(wine, pink);
  static Color get accentTint => _pick(rose, const Color(0xFF3A2E38));
  static Color get border => _pick(taupe, const Color(0xFF3D353E));
  static Color get chipBorder => _pick(taupe, const Color(0xFF554A55));
  static Color get selectedTint => accentTint;
  static Color get background => _pick(cream, const Color(0xFF141116));
  static Color get card => _pick(sand, const Color(0xFF201B22));
  static Color get highlight => _pick(green, pink);
  static Color get error => _pick(const Color(0xFFB3261E), const Color(0xFFFF8A80));
  static Color get preview => _pick(forest, const Color(0xFF3A2E38));
}
