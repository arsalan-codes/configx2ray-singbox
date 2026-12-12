import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../events.dart';
import '../i18n/app_strings.dart';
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

    final wide = MediaQuery.sizeOf(context).width >= 760;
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

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 62,
        titleSpacing: 20,
        title: const BrandWordmark(height: 24),
        actions: [
          StatusPill(controller: controller, strings: strings),
          const SizedBox(width: 14),
        ],
      ),
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _open,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final destination in destinations)
                  NavigationRailDestination(
                    icon: destination.icon,
                    selectedIcon: destination.selectedIcon,
                    label: Text(destination.label),
                  ),
              ],
            ),
          if (wide) const VerticalDivider(width: 1),
          Expanded(
            key: const ValueKey('pages'),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: IndexedStack(index: _index, children: pages),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: wide ? null : SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: NavigationBar(
            height: 66,
            elevation: 0,
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            indicatorColor: AppColors.softMint,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            selectedIndex: _index,
            onDestinationSelected: _open,
            destinations: destinations,
          ),
        ),
      ),
    );
  }
}

/// Compact connection state chip; tapping toggles the tunnel.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.controller,
    required this.strings,
  });

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final connected = controller.isConnected;
    final phase = controller.phase;
    final connecting = phase == VpnPhase.connecting;
    final transitioning =
        connecting ||
        phase == VpnPhase.disconnecting ||
        phase == VpnPhase.reconnecting;
    final action = connected || connecting ? strings.disconnect : strings.connect;
    final label = switch (phase) {
      VpnPhase.reconnecting => strings.reconnecting,
      VpnPhase.connecting => strings.statusConnectingShort,
      VpnPhase.disconnecting => strings.disconnecting,
      VpnPhase.connected => strings.protectedNow,
      _ => strings.statusOff,
    };
    final color = connected ? AppColors.mintDeep : AppColors.muted;

    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: action,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: controller.canConnect || connecting
              ? (connected || connecting
                    ? controller.disconnect
                    : controller.connect)
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: connected ? AppColors.softMint : AppColors.section,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: connected
                    ? AppColors.mint.withValues(alpha: 0.45)
                    : AppColors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (transitioning)
                  SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: color,
                    ),
                  )
                else
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: connected ? AppColors.mintDeep : AppColors.faint,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: connected ? AppColors.mintDeep : AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
