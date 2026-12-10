/// Persian/English language switch used across the app.
enum AppLanguage {
  fa,
  en;

  bool get isPersian => this == AppLanguage.fa;

  String get code => this == AppLanguage.fa ? 'fa' : 'en';
}
