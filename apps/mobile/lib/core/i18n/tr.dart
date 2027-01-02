import 'language_controller.dart';
import 'translations.dart';

/// Translates a piece of screen text into the chosen language.
/// The English wording is the key; {0}, {1} are replaced by the values given.
String tr(String english, [Map<String, Object?> values = const {}]) {
  final code = LanguageController.code.value;
  var text = code == 'en' ? english : (translations[code]?[english] ?? english);
  values.forEach((key, value) {
    text = text.replaceAll('{$key}', '$value');
  });
  return text;
}
