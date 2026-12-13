import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../events.dart';
import '../i18n/locale_controller.dart';
import '../theme.dart';
import '../update/update_controller.dart';
import '../vpn_controller.dart';
import 'brand.dart';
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
    setState(() => _index = index);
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
                  icon: Icon(_index == 3 ? Icons.close_rounded : Icons.settings_outlined),
                ),
                title: const BrandWordmark(height: 23),
                actions: [
                  Tooltip(
                    message: action,
                    child: Switch(
                      key: const ValueKey('vpn-switch'),
                      value: on,
                      activeThumbColor: Colors.white,
                      activeTrackColor: AppColors.mintDeep,
                      inactiveTrackColor: const Color(0xFFCCD5DF),
                      inactiveThumbColor: Colors.white,
                      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
                      thumbIcon: WidgetStatePropertyAll(Icon(
                        stopping || connecting ? Icons.more_horiz : Icons.power_settings_new_rounded,
                        color: on ? AppColors.mintDeep : AppColors.muted,
                        size: 17,
                      )),
                      onChanged: stopping || (!controller.canConnect && !connecting)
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
                  const SizedBox(width: 8),
                ],
              ),
              body: SafeArea(
                top: false,
                bottom: false,
                child: IndexedStack(index: _index, children: pages),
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
