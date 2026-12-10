import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'i18n/locale_controller.dart';
import 'theme.dart';
import 'ui/home_page.dart';

class ArpApp extends StatelessWidget {
  const ArpApp({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = context.watch<LocaleController>();
    return MaterialApp(
      title: 'arsalanConfs',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: locale.locale,
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const HomePage(),
    );
  }
}
