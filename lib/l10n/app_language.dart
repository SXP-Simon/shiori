import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// The application language is independent of title transliteration and audio.
/// Always use English for a fresh installation, regardless of the host locale.
enum AppLanguage {
  en('English'),
  zh('简体中文');

  const AppLanguage(this.nativeName);

  final String nativeName;
  Locale get locale => Locale(name);
  bool get isChinese => this == AppLanguage.zh;
  String tr(String chinese, String english) => isChinese ? chinese : english;

  static const localizationsDelegates = GlobalMaterialLocalizations.delegates;
  static const supportedLocales = [Locale('en'), Locale('zh')];

  static AppLanguage fromCode(Object? code) => code == zh.name ? zh : en;
}

extension ShioriLocalizations on BuildContext {
  AppLanguage get appLanguage =>
      AppLanguage.fromCode(Localizations.maybeLocaleOf(this)?.languageCode);
  bool get isChinese => appLanguage.isChinese;
  String tr(String chinese, String english) => appLanguage.tr(chinese, english);
}
