import 'package:flutter/material.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:mmkv/mmkv.dart';
import 'package:provider/provider.dart';

import 'src/app.dart';
import 'src/vpn_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BootstrapApp());
}

/// Initialises storage and the sing-box core before the real UI mounts.
class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key});

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  late Future<VpnController> _boot = _initialise();

  Future<VpnController> _initialise() async {
    await MMKV.initialize();
    await FlutterSingBox().init();
    final controller = VpnController();
    await controller.load();
    return controller;
  }

  void _retry() {
    setState(() => _boot = _initialise());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<VpnController>(
      future: _boot,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return ChangeNotifierProvider.value(
            value: snapshot.data!,
            child: const ArpApp(),
          );
        }
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF34D399).withValues(alpha: 0.12),
                        border: Border.all(color: const Color(0xFF34D399)),
                      ),
                      child: const Icon(
                        Icons.bolt_rounded,
                        size: 44,
                        color: Color(0xFF34D399),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'arsalanConfs',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'sing-box VPN',
                      style: TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                    const SizedBox(height: 28),
                    if (snapshot.hasError) ...[
                      const Icon(Icons.error_outline_rounded,
                          color: Colors.redAccent),
                      const SizedBox(height: 10),
                      Text(
                        'راه‌اندازی هسته ناموفق بود:\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, height: 1.5),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: _retry,
                        child: const Text('تلاش دوباره'),
                      ),
                    ] else ...[
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'آماده‌سازی هسته sing-box…',
                        style: TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'اجرای اول در ویندوز ممکن است چند لحظه طول بکشد.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 10, color: Colors.white30),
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
