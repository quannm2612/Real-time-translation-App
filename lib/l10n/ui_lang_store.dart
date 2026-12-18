/// Nhớ ngôn ngữ hiển thị đã chọn.
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';

const String _key = 'uiLanguage';

/// Gọi trước khi hiện màn hình đầu. Chưa từng chọn: điện thoại đang để tiếng Hàn → tiếng Hàn, còn lại → tiếng Việt.
Future<void> loadUiLang(String deviceLanguage) async {
  String? saved;
  try {
    saved = (await SharedPreferences.getInstance().timeout(const Duration(seconds: 2))).getString(_key);
  } catch (_) {}
  uiLang = UiLang.values.asNameMap()[saved] ?? (deviceLanguage == 'ko' ? UiLang.ko : UiLang.vi);
}

Future<void> saveUiLang(UiLang lang) async {
  uiLang = lang;
  try {
    await (await SharedPreferences.getInstance()).setString(_key, lang.name);
  } catch (_) {}
}
