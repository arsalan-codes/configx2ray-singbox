import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../i18n/app_strings.dart';
import '../i18n/locale_controller.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../vpn_controller.dart';
import 'app_drawer.dart';
import 'connection_card.dart';
import 'servers_page.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  StatsPeriod _period = StatsPeriod.today;

  void _openServers({String? country}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ServersPage(initialCountry: country),
      ),
    );
  }

  Future<void> _copySummary(AppStrings strings) async {
    final controller = context.read<VpnController>();
    final server = controller.activeServer;
    final summary = server == null
        ? strings.appName
        : '${strings.appName} • '
              '${countryName(server.countryCode, strings.language)} • '
              '${strings.server(server.number)} • '
              '${strings.bytes(controller.dataFor(_period))}';
    await Clipboard.setData(ClipboardData(text: summary));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(strings.copied)));
  }

  String _periodLabel(AppStrings strings, StatsPeriod period) {
    return switch (period) {
      StatsPeriod.today => strings.today,
      StatsPeriod.month => strings.thisMonth,
      StatsPeriod.all => strings.allTime,
    };
  }

  void _showDataSheet(AppStrings strings) {
    final controller = context.read<VpnController>();
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.dataEncrypted,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${strings.period}: ${_periodLabel(strings, _period)}',
                style: const TextStyle(fontSize: 12, color: AppColors.faint),
              ),
              const SizedBox(height: 18),
              _SheetRow(
                label: '${strings.received} (${strings.session})',
                value: strings.bytes(controller.receivedBytes),
              ),
              const SizedBox(height: 12),
              _SheetRow(
                label: '${strings.sent} (${strings.session})',
                value: strings.bytes(controller.sentBytes),
              ),
              const SizedBox(height: 12),
              const Divider(height: 24),
              _SheetRow(
                label: strings.total,
                value: strings.bytes(controller.dataFor(_period)),
                emphasize: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showTimeSheet(AppStrings strings) {
    final controller = context.read<VpnController>();
    final since = controller.connectedSince;
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.connectedTime,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 18),
              _SheetRow(
                label: strings.startedAt,
                value: since == null
                    ? '—'
                    : '${strings.date(since)}  ${strings.clock(since)}',
              ),
              const SizedBox(height: 12),
              _SheetRow(
                label: strings.durationLabel,
                value: strings.duration(
                  Duration(seconds: controller.connectedSeconds),
                ),
                emphasize: true,
              ),
              const SizedBox(height: 12),
              _SheetRow(
                label: strings.successfulConnections,
                value: strings.digits(controller.successfulConnections),
              ),
              const SizedBox(height: 12),
              _SheetRow(
                label: strings.failedConnections,
                value: strings.digits(controller.failedConnections),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VpnController>();
    final locale = context.watch<LocaleController>();
    final strings = locale.strings;
    final error = controller.error;

    final countries = controller.catalog.countries.toList(growable: false)
      ..sort((a, b) {
        final byCount = b.count.compareTo(a.count);
        if (byCount != 0) return byCount;
        return a
            .name(strings.language)
            .toLowerCase()
            .compareTo(b.name(strings.language).toLowerCase());
      });
    final topCountries = countries.take(3).toList(growable: false);
    final featured = controller.featuredServers();

    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        toolbarHeight: 64,
        leadingWidth: 56,
        leading: IconButton(
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          icon: const Icon(Icons.menu_rounded, size: 26),
          tooltip: strings.menu,
        ),
        title: Text(
          strings.appName,
          style: const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.6,
            color: AppColors.ink,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: Center(
              child: _ConnectToggle(controller: controller, strings: strings),
            ),
          ),
        ],
      ),
      drawer: AppDrawer(controller: controller, locale: locale),
      body: RefreshIndicator(
        color: AppColors.mint,
        backgroundColor: Colors.white,
        onRefresh: controller.refresh,
        child: ListView(
          padding: EdgeInsets.zero,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            ConnectionHeaderCard(
              controller: controller,
              strings: strings,
              onCopy: () => _copySummary(strings),
            ),
            if (error != null)
              ErrorBanner(
                message: strings.errorMessage(error),
                onDismiss: controller.clearError,
                onRetry: controller.fetching ? null : controller.refresh,
                retryLabel: strings.retry,
              ),
            if (featured.isNotEmpty)
              for (var index = 0; index < featured.length; index++) ...[
                ServerRow(
                  server: featured[index],
                  strings: strings,
                  delay: controller.delayOf(featured[index]),
                  badge: _badgeFor(controller, featured[index], strings),
                  selected: controller.selectedServerTag == featured[index].tag,
                  onTap: () => controller.selectServer(featured[index]),
                ),
                if (index != featured.length - 1) const Divider(height: 1),
              ]
            else
              _EmptyServers(
                controller: controller,
                strings: strings,
                onRetry: controller.refresh,
              ),
            SectionBand(
              title: strings.servers,
              subtitle: strings.serversAndCountries(
                controller.serverCount,
                controller.countryCount,
              ),
              showChevron: true,
              onTap: () => _openServers(),
            ),
            if (topCountries.isEmpty)
              _EmptyServers(
                controller: controller,
                strings: strings,
                onRetry: controller.refresh,
              )
            else
              for (var index = 0; index < topCountries.length; index++) ...[
                _CountryRow(
                  country: topCountries[index],
                  strings: strings,
                  delay: controller.catalog.countryDelay(
                    topCountries[index].code,
                    controller.delays,
                  ),
                  onTap: () => _openServers(country: topCountries[index].code),
                ),
                if (index != topCountries.length - 1) const Divider(height: 1),
              ],
            SectionBand(
              title: strings.statistics,
              child: _PeriodTabs(
                period: _period,
                strings: strings,
                onChanged: (period) => setState(() => _period = period),
              ),
            ),
            StatRow(
              icon: Icons.shield_rounded,
              color: AppColors.cyan,
              title: strings.dataEncrypted,
              value: strings.bytes(controller.dataFor(_period)),
              onTap: () => _showDataSheet(strings),
            ),
            const Divider(height: 1),
            StatRow(
              icon: Icons.timer_rounded,
              color: AppColors.mint,
              title: strings.connectedTime,
              value: strings.duration(
                Duration(seconds: controller.connectedSeconds),
              ),
              onTap: () => _showTimeSheet(strings),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 26),
              child: Column(
                children: [
                  Text(
                    controller.serviceNeedsInstall
                        ? strings.serviceInstallHint
                        : strings.footerNote,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.7,
                      color: AppColors.faint,
                    ),
                  ),
                  if (Platform.isWindows) ...[
                    const SizedBox(height: 4),
                    Text(
                      strings.selectionHint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 10,
                        color: Color(0xFFC5CBD2),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _badgeFor(
    VpnController controller,
    ServerInfo server,
    AppStrings strings,
  ) {
    final active = controller.activeServer;
    if (active != null && active.tag == server.tag) return strings.primary;
    final recommended = controller.recommendedServer;
    if (recommended != null && recommended.tag == server.tag) {
      return strings.recommended;
    }
    return null;
  }
}

class _ConnectToggle extends StatelessWidget {
  const _ConnectToggle({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final connected = controller.isConnected;
    final busy = controller.busy || controller.isTransitioning;
    final enabled = controller.canConnect;
    return Semantics(
      button: true,
      label: connected ? strings.disconnect : strings.connect,
      child: Tooltip(
        message: connected ? strings.disconnect : strings.connect,
        child: GestureDetector(
          onTap: enabled
              ? (connected ? controller.disconnect : controller.connect)
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 62,
            height: 34,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              color: connected ? null : const Color(0xFFE2E6EA),
              gradient: connected
                  ? const LinearGradient(
                      colors: [AppColors.mint, Color(0xFF36E0B7)],
                    )
                  : null,
              boxShadow: connected
                  ? [
                      BoxShadow(
                        color: AppColors.mint.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: connected
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.mintDeep,
                        ),
                      )
                    : Icon(
                        connected
                            ? Icons.shield_rounded
                            : Icons.power_settings_new_rounded,
                        size: 17,
                        color: connected
                            ? AppColors.mintDeep
                            : const Color(0xFF8C949E),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PeriodTabs extends StatelessWidget {
  const _PeriodTabs({
    required this.period,
    required this.strings,
    required this.onChanged,
  });

  final StatsPeriod period;
  final AppStrings strings;
  final ValueChanged<StatsPeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GraphTab(
          label: strings.today,
          active: period == StatsPeriod.today,
          onTap: () => onChanged(StatsPeriod.today),
        ),
        const Text(
          '|',
          style: TextStyle(fontSize: 12, color: Color(0xFFC3C9D0)),
        ),
        GraphTab(
          label: strings.thisMonth,
          active: period == StatsPeriod.month,
          onTap: () => onChanged(StatsPeriod.month),
        ),
        const Text(
          '|',
          style: TextStyle(fontSize: 12, color: Color(0xFFC3C9D0)),
        ),
        GraphTab(
          label: strings.allTime,
          active: period == StatsPeriod.all,
          onTap: () => onChanged(StatsPeriod.all),
        ),
      ],
    );
  }
}

class _CountryRow extends StatelessWidget {
  const _CountryRow({
    required this.country,
    required this.strings,
    required this.delay,
    required this.onTap,
  });

  final ServerCountry country;
  final AppStrings strings;
  final int delay;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              FlagBadge(server: country.servers.first, size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      country.name(strings.language),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.serversCount(country.count),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              DelayText(milliseconds: delay, strings: strings),
              const SizedBox(width: 2),
              Icon(
                rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                size: 20,
                color: AppColors.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyServers extends StatelessWidget {
  const _EmptyServers({
    required this.controller,
    required this.strings,
    required this.onRetry,
  });

  final VpnController controller;
  final AppStrings strings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        children: [
          if (controller.fetching)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            )
          else
            const Icon(
              Icons.cloud_off_rounded,
              size: 24,
              color: AppColors.faint,
            ),
          const SizedBox(height: 8),
          Text(
            controller.fetching
                ? strings.fetchingServers
                : strings.noServersFound,
            style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
          ),
          if (!controller.fetching) ...[
            const SizedBox(height: 4),
            TextButton(onPressed: onRetry, child: Text(strings.retry)),
          ],
        ],
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: emphasize ? 14 : 13,
              fontWeight: emphasize ? FontWeight.w700 : FontWeight.w400,
              color: emphasize ? AppColors.ink : AppColors.muted,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: emphasize ? 15 : 13,
            fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500,
            color: AppColors.ink,
          ),
        ),
      ],
    );
  }
}
