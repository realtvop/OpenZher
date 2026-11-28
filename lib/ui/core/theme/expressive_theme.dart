import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive theme configuration built on `material_3_expressive`.
class ExpressiveTheme {
  ExpressiveTheme._();

  static const Color seedColor = Color(0xFF2E5A44);

  static final _lightData = M3EThemeData.light(seedColor: seedColor);
  static final _darkData = _lightData.deriveDarkTemplate();

  static M3EThemeData lightData() => _lightData;
  static M3EThemeData darkData() => _darkData;

  static final ThemeData lightTheme = _lightData.toThemeData();
  static final ThemeData darkTheme = _darkData.toThemeData();
}
