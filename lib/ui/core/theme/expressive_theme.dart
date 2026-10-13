import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive theme configuration built on `material_3_expressive`.
class ExpressiveTheme {
  ExpressiveTheme._();

  static const Color seedColor = Color(0xFF2E5A44);

  static M3EThemeData lightData() {
    return M3EThemeData.light(seedColor: seedColor);
  }

  static M3EThemeData darkData() {
    return M3EThemeData.dark(seedColor: seedColor);
  }
}
