import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:mmkv/mmkv.dart';
import 'package:provider/provider.dart';

import 'src/app.dart';
import 'src/i18n/locale_controller.dart';
import 'src/theme.dart';
import 'src/ui/brand.dart';
import 'src/update/update_controller.dart';
import 'src/vpn_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  runApp(const BootstrapApp());
}

/// Initialises storage, the language preference and the sing-box core before
/// the real UI mounts.
class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key});

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  final LocaleController _locale = LocaleController();
  final UpdateController _updates = UpdateController();
  late Future<VpnController> _boot = _initialise();

  Future<VpnController> _initialise() async {
    await _locale.load();
    if (mounted) setState(() {});
    await MMKV.initialize();
    await FlutterSingBox().init();
    final controller = VpnController();
    await controller.load();
    await _updates.load();
    // Never block startup on the network; the banner appears when it settles.
    unawaited(_updates.autoCheckIfDue());
    return controller;
  }

  @override
  void dispose() {
    _updates.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() => _boot = _initialise());
  }

  @override
  Widget build(BuildContext context) {
    final strings = _locale.strings;
    return FutureBuilder<VpnController>(
      future: _boot,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: snapshot.data!),
              ChangeNotifierProvider.value(value: _locale),
              ChangeNotifierProvider.value(value: _updates),
            ],
            child: const ArpApp(),
          );
        }
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 86,
                      height: 86,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            AppColors.gradientStart,
                            AppColors.gradientEnd,
                          ],
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const BrandMark(size: 66),
                    ),
                    const SizedBox(height: 18),
                    const BrandWordmark(height: 26),
                    const SizedBox(height: 28),
                    if (snapshot.hasError) ...[
                      const Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.danger,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        strings.pick(
                          'راه‌اندازی هسته ناموفق بود.',
                          'Failed to start the VPN core.',
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'Vazirmatn',
                          fontSize: 13,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _retry,
                        child: Text(strings.pick('تلاش دوباره', 'Retry')),
                      ),
                    ] else ...[
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: AppColors.mint,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        strings.pick('در حال آماده‌سازی…', 'Getting ready…'),
                        style: const TextStyle(
                          fontFamily: 'Vazirmatn',
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
