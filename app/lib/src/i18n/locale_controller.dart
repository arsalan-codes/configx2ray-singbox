import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_strings.dart';
import 'language.dart';

const _kLanguage = 'app_language';

/// Persists the UI language and exposes the matching strings/locale.
class LocaleController extends ChangeNotifier {
  AppLanguage _language = AppLanguage.fa;
  SharedPreferences? _prefs;

  AppLanguage get language => _language;
  AppStrings get strings => AppStrings(_language);
  Locale get locale => Locale(_language.code);
  bool get isPersian => _language.isPersian;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final stored = _prefs!.getString(_kLanguage);
    _language = AppLanguage.values.firstWhere(
      (value) => value.code == stored,
      orElse: () => AppLanguage.fa,
    );
    notifyListeners();
  }

  Future<void> setLanguage(AppLanguage language) async {
    if (_language == language) return;
    _language = language;
    notifyListeners();
    await _prefs?.setString(_kLanguage, language.code);
  }

  Future<void> toggle() =>
      setLanguage(isPersian ? AppLanguage.en : AppLanguage.fa);
}
