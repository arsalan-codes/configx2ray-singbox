import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../events.dart';
import '../i18n/locale_controller.dart';
import '../i18n/app_strings.dart';
import '../theme.dart';
import '../update/update_controller.dart';
import '../vpn_controller.dart';
import 'home_tab.dart';
import 'locations_tab.dart';
import 'settings_tab.dart';
import 'stats_tab.dart';

/// Four-tab shell: home, locations, statistics and settings.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  int _index = 0;
  // Building every tab up front costs a full rebuild of four screens on each
  // controller notification. A tab is built the first time it is opened and
  // kept alive afterwards by the IndexedStack.
  final Set<int> _visited = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    context.read<VpnController>().setForeground(resumed);
    if (!resumed) return;
    context.read<UpdateController>().onAppResumed();
  }

  void _open(int index) {
    if (_index == index) return;
    context.read<VpnController>().setLocationsVisible(index == 1);
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VpnController>();
    final updates = context.watch<UpdateController>();
    final locale = context.watch<LocaleController>();
    final strings = locale.strings;

    final pages = <Widget>[
      HomeTab(
        controller: controller,
        updates: updates,
        strings: strings,
        onOpenLocations: () => _open(1),
        onOpenSettings: () => _open(3),
      ),
      LocationsTab(controller: controller, strings: strings),
      StatsTab(controller: controller, strings: strings),
      SettingsTab(
        controller: controller,
        updates: updates,
        strings: strings,
        locale: locale,
      ),
    ];

    final destinations = [
      NavigationDestination(
        icon: const Icon(Icons.home_outlined),
        selectedIcon: const Icon(Icons.home_rounded),
        label: strings.homeTab,
      ),
      NavigationDestination(
        icon: const Icon(Icons.public_outlined),
        selectedIcon: const Icon(Icons.public_rounded),
        label: strings.locationsTab,
      ),
      NavigationDestination(
        icon: const Icon(Icons.insights_outlined),
        selectedIcon: const Icon(Icons.insights_rounded),
        label: strings.statsTab,
      ),
      NavigationDestination(
        icon: const Icon(Icons.tune_outlined),
        selectedIcon: const Icon(Icons.tune_rounded),
        label: strings.settingsTab,
      ),
    ];

    final stopping = controller.phase == VpnPhase.disconnecting;
    final connecting = controller.phase == VpnPhase.connecting || controller.isReconnecting;
    final on = controller.isConnected || connecting;
    final needsConfig = (controller.isChain && !controller.chainReady) ||
        (controller.core == CoreKind.psiphon && controller.usesAndroidCore &&
            !controller.psiphonAvailable);
    final action = on ? strings.disconnect : needsConfig ? strings.settingsTab : strings.connect;
    return ColoredBox(
      color: const Color(0xFFE2EAF1),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 390, maxHeight: 844),
          child: Material(
            key: const ValueKey('client-frame'),
            elevation: 8,
            shadowColor: const Color(0x33233245),
            clipBehavior: Clip.antiAlias,
            child: Scaffold(
              appBar: AppBar(
                toolbarHeight: 60,
                centerTitle: true,
                leading: IconButton(
                  tooltip: strings.settingsTab,
                  onPressed: () => _open(_index == 3 ? 0 : 3),
                  icon: Icon(_index == 3 ? Icons.close_rounded : Icons.menu_rounded),
                ),
                backgroundColor: const Color(0xFFFAFAFB),
                surfaceTintColor: Colors.transparent,
                title: Text(strings.appName, style: const TextStyle(fontWeight: FontWeight.w400, fontSize: 26, color: Color(0xFF37373C))),
                actions: [
                  Tooltip(
                    message: action,
                    child: MergeSemantics(
                      // One node for the switch: its state plus the action name,
                      // instead of an unlabelled "switch, off" to a screen reader.
                      child: Semantics(
                        label: action,
                        child: Switch(
                          key: const ValueKey('vpn-switch'),
                          value: on,
                          activeThumbColor: Colors.white,
                          activeTrackColor: const Color(0xFF69DEA8),
                          inactiveTrackColor: const Color(0xFFCCD5DF),
                          inactiveThumbColor: Colors.white,
                          trackOutlineColor:
                              const WidgetStatePropertyAll(Colors.transparent),
                          thumbIcon: WidgetStatePropertyAll(Icon(
                            stopping || connecting
                                ? Icons.more_horiz
                                : on
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            color: on ? AppColors.mintDeep : AppColors.muted,
                            size: 17,
                          )),
                          onChanged:
                              stopping || (!controller.canConnect && !connecting)
                              ? null
                              : (enable) {
                                  if (!enable) {
                                    controller.disconnect();
                                  } else if (needsConfig) {
                                    _open(3);
                                  } else {
                                    controller.connect();
                                  }
                                },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              body: SafeArea(
                top: false,
                bottom: false,
                child: Column(children: [
                  if (controller.phase == VpnPhase.connecting)
                    _Startup(controller: controller, strings: strings),
                  if (controller.error != null && _index != 0 && !on)
                    Material(
                      color: AppColors.danger.withValues(alpha: .09),
                      child: Row(children: [
                        const SizedBox(width: 14),
                        Expanded(child: Text(strings.errorMessage(controller.error!),
                            maxLines: 3, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.danger, fontSize: 12))),
                        IconButton(onPressed: controller.clearError,
                            tooltip: strings.close, icon: const Icon(Icons.close_rounded)),
                      ]),
                    ),
                  Expanded(
                child: IndexedStack(
                  index: _index,
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      _visited.contains(i)
                          ? pages[i]
                          : const SizedBox.shrink(),
                  ],
                ),
              ),
                ]),
              ),
              bottomNavigationBar: DecoratedBox(
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: NavigationBar(
                  height: 66,
                  elevation: 0,
                  backgroundColor: Colors.white,
                  surfaceTintColor: Colors.transparent,
                  indicatorColor: AppColors.softMint,
                  selectedIndex: _index,
                  onDestinationSelected: _open,
                  destinations: destinations,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Show progress on the screen where the user actually flipped the switch.
class _Startup extends StatelessWidget {
  const _Startup({required this.controller, required this.strings});
  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final step = controller.connectionStep;
    final value = step == ConnectionStep.tor ? controller.torProgress : null;
    final attempt = s.digits(controller.xrayAttempt);
    final text = switch (step) {
      ConnectionStep.preparing => s.pick('آماده‌سازی اتصال', 'Preparing connection'),
      ConnectionStep.tor when value == null => s.pick('راه‌اندازی Tor', 'Starting Tor'),
      ConnectionStep.tor when value! < 80 => s.pick('اتصال به شبکهٔ Tor', 'Joining Tor'),
      ConnectionStep.tor => s.pick('ساخت مسیر Tor', 'Building Tor circuit'),
      ConnectionStep.psiphon => s.pick('برقراری تونل سایفون', 'Connecting to Psiphon'),
      ConnectionStep.aether => s.pick('یافتن مسیر Aether', 'Discovering an Aether route'),
      ConnectionStep.xray => s.pick('آماده‌سازی موتور Xray · تلاش $attempt', 'Preparing the Xray engine · attempt $attempt'),
      ConnectionStep.verifying => s.pick('بررسی عبور ترافیک واقعی', 'Checking that traffic really flows'),
      ConnectionStep.tunnel => s.pick('فعال‌سازی VPN', 'Starting VPN'),
    };
    return Material(
      color: AppColors.softMint,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const SizedBox(width: 12),
          const Icon(Icons.route_rounded, color: AppColors.mintDeep, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              label: value == null ? text : '$text ${s.digits(value)}%',
              child: ExcludeSemantics(
                child: Text(text, style: const TextStyle(fontSize: 13,
                    fontWeight: FontWeight.w600, color: AppColors.ink)),
              ),
            ),
          ),
          if (value != null) Text('${s.digits(value)}%', textDirection: TextDirection.ltr),
          TextButton(onPressed: controller.disconnect, child: Text(s.cancel)),
        ]),
        LinearProgressIndicator(value: value == null ? null : value / 100,
            minHeight: 3, semanticsLabel: text),
      ]),
    );
  }
}
