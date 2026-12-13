import 'package:flutter/material.dart';

import '../errors.dart';
import '../events.dart';
import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../update/update_controller.dart';
import '../vpn_controller.dart';
import 'health_badge.dart';
import 'chart.dart';
import 'update_card.dart';
import 'widgets.dart';

/// Dashboard: live state, one-tap connect, best locations and quick stats.
class HomeTab extends StatelessWidget {
  const HomeTab({
    super.key,
    required this.controller,
    required this.updates,
    required this.strings,
    required this.onOpenLocations,
    required this.onOpenSettings,
  });

  final VpnController controller;
  final UpdateController updates;
  final AppStrings strings;
  final VoidCallback onOpenLocations;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final error = controller.error;
    final ranked = controller.isLocalProxyCore ? const <ServerInfo>[] : _rankedServers(controller);

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _HeroCard(
          controller: controller,
          strings: strings,
          onOpenLocations: onOpenLocations,
          onOpenSettings: onOpenSettings,
        ),
        if (controller.isReconnecting)
          _ReconnectBanner(controller: controller, strings: strings),
        if (updates.updateAvailable && !updates.dismissed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _UpdateBanner(
              updates: updates,
              strings: strings,
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: ErrorBanner(
              message: strings.errorMessage(error),
              onDismiss: controller.clearError,
              onRetry: switch (error.kind) {
                AppErrorKind.coreUnavailable || AppErrorKind.chainIncomplete => onOpenSettings,
                AppErrorKind.xrayFailed => onOpenLocations,
                AppErrorKind.connection ||
                AppErrorKind.serviceStart ||
                AppErrorKind.vpnPermission =>
                  controller.canConnect ? controller.connect : null,
                _ => controller.fetching ? null : controller.refresh,
              },
              retryLabel: strings.retry,
            ),
          ),
        if (controller.isChain)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: OutlinedButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.link_rounded),
              label: Text(strings.chainEdit),
            ),
          ),
        if (!controller.isLocalProxyCore) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: _SmartCard(
              controller: controller,
              strings: strings,
              onOpenLocations: onOpenLocations,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    strings.bestLocations,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onOpenLocations,
                  child: Text(strings.seeAll),
                ),
              ],
            ),
          ),
          if (ranked.isEmpty)
            _EmptyLocations(strings: strings, controller: controller)
          else
            for (final server in ranked.take(3))
              _QuickLocationRow(
                server: server,
                delay: controller.delayOf(server),
                strings: strings,
                favorite: controller.isFavorite(server.countryCode),
                onTap: () async {
                  await controller.selectServer(server);
                  if (!controller.isConnected && controller.error == null) {
                    await controller.connect();
                  }
                },
                onFavorite: () => controller.toggleFavorite(server.countryCode),
              ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
          child: _SummaryRow(controller: controller, strings: strings),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
          child: Column(
            children: [
              Text(
                controller.isConnected ? strings.footerNote : strings.tapToConnect,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 10.5,
                  height: 1.7,
                  color: AppColors.faint,
                ),
              ),
              const SizedBox(height: 6),
              InkWell(
                onTap: onOpenSettings,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    '${strings.appName} · ${strings.versionLabel}',
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static List<ServerInfo> _rankedServers(VpnController controller) {
    final servers = controller.availableServers.where((s) => !controller.isQuarantined(s)).toList();
    servers.sort((a, b) {
      final scoreA = controller.scoreOf(a) ?? double.infinity;
      final scoreB = controller.scoreOf(b) ?? double.infinity;
      final order = scoreA.compareTo(scoreB);
      return order == 0 ? a.feedRank.compareTo(b.feedRank) : order;
    });
    return servers;
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.controller,
    required this.strings,
    required this.onOpenLocations,
    required this.onOpenSettings,
  });

  final VpnController controller;
  final AppStrings strings;
  final VoidCallback onOpenLocations;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final connected = controller.isConnected;
    final connecting = controller.phase == VpnPhase.connecting;
    final local = controller.isLocalProxyCore;
    final server = controller.activeServer;
    final core = switch (controller.core) {
      CoreKind.singbox => strings.coreSingbox,
      CoreKind.xray => strings.coreXray,
      CoreKind.chain => strings.chainTitle,
      _ => controller.localProxyLabel,
    };
    final location = controller.isChain
        ? (controller.chainReady || connected ? '\u2066${controller.chainPath}\u2069' : strings.chainEdit)
        : local
        ? core
        : server == null
        ? strings.fastestAutomatic
        : '${server.flag}  ${countryName(server.countryCode, strings.language)}'
          ' · ${strings.server(server.number)}';
    final state = switch (controller.phase) {
      VpnPhase.connected when controller.core != CoreKind.singbox && controller.lastHealthCheckMs == null =>
        controller.hasHealthSamples
            ? strings.pick('مسیر پاسخ نمی‌دهد', 'Route not responding')
            : strings.pick('در حال بررسی مسیر', 'Checking route'),
      VpnPhase.connected => strings.secureConnection,
      VpnPhase.connecting => strings.statusConnectingShort,
      VpnPhase.disconnecting => strings.disconnecting,
      VpnPhase.reconnecting => strings.reconnecting,
      _ => strings.notConnected,
    };
    final latency = connected ? controller.activeDelay : 0;

    return Column(
      children: [
        SectionBand(
          title: state,
          subtitle: location,
          onTap: local ? onOpenSettings : onOpenLocations,
          showChevron: true,
          child: connected ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FittedBox(fit: BoxFit.scaleDown,
              child: _SessionLine(controller: controller, strings: strings)),
          ) : null,
        ),
        ColoredBox(
          color: Colors.white,
          child: Column(children: [
            if (connecting || controller.isReconnecting || controller.fetching)
              const LinearProgressIndicator(minHeight: 2),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _RouteNode(
                  icon: switch (controller.networkType) {
                    'mobile' => Icons.signal_cellular_alt_rounded,
                    'ethernet' => Icons.lan_outlined,
                    'wifi' => Icons.wifi_rounded,
                    'none' => Icons.wifi_off_rounded,
                    _ => Icons.devices_rounded,
                  },
                  label: strings.networkName(controller.networkType),
                  caption: strings.networkLabel,
                  color: const Color(0xFF217CAD),
                  onTap: onOpenSettings,
                )),
                _RouteLink(active: connected),
                Expanded(child: _RouteNode(
                  icon: connected ? Icons.verified_user_rounded : Icons.shield_outlined,
                  label: core,
                  caption: strings.coreLabel,
                  color: AppColors.mintDeep,
                  onTap: onOpenSettings,
                )),
                _RouteLink(active: connected),
                Expanded(child: _RouteNode(
                  icon: Icons.public_rounded,
                  label: latency > 0 ? strings.delay(latency) : '—',
                  caption: strings.latency,
                  color: const Color(0xFF795CBF),
                  onTap: local ? onOpenSettings : onOpenLocations,
                )),
              ]),
            ),
            if (connected && server != null && !local)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Center(child: Row(mainAxisSize: MainAxisSize.min, children: [
                  HealthBadge(label: controller.healthLabelOf(server), strings: strings),
                ])),
              ),
            const Divider(),
            _Monitor(controller: controller, strings: strings),
          ]),
        ),
      ],
    );
  }
}

class _RouteLink extends StatelessWidget {
  const _RouteLink({required this.active});
  final bool active;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 25),
    child: Row(children: List.generate(4, (_) => AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(horizontal: 1.5),
      width: 4, height: 4,
      decoration: BoxDecoration(shape: BoxShape.circle,
        color: active ? AppColors.mint : const Color(0xFFCDD7E2)),
    ))),
  );
}

class _RouteNode extends StatelessWidget {
  const _RouteNode({required this.icon, required this.label, required this.caption,
    required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final String caption;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap, borderRadius: BorderRadius.circular(14),
    child: Column(children: [
      Container(
        width: 54, height: 54,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: color.withValues(alpha: .09),
          border: Border.all(color: color.withValues(alpha: .23), width: 1.5)),
        child: Icon(icon, size: 26, color: color),
      ),
      const SizedBox(height: 8),
      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: AppColors.muted)),
    ]),
  );
}

class _Monitor extends StatefulWidget {
  const _Monitor({required this.controller, required this.strings});
  final VpnController controller;
  final AppStrings strings;
  @override
  State<_Monitor> createState() => _MonitorState();
}

class _MonitorState extends State<_Monitor> {
  GraphMetric metric = GraphMetric.usage;
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = widget.strings;
    return Column(children: [
      _LiveSpeeds(controller: c, strings: s),
      ValueListenableBuilder<int>(
        valueListenable: c.graphRevision,
        builder: (_, revision, child) => Stack(alignment: Alignment.center, children: [
          TrafficChart(usage: c.usageSamples, latency: c.latencySamples, loss: c.lossSamples,
            metric: metric, connected: c.isConnected, height: 110),
          if (c.isConnected)
            PositionedDirectional(
              top: 0, start: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: .92),
                    borderRadius: BorderRadius.circular(6)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(switch (metric) {
                    GraphMetric.usage => c.trafficKnown
                        ? s.rate(c.downlinkRate + c.uplinkRate) : '—',
                    GraphMetric.latency => s.delay(c.activeDelay),
                    GraphMetric.loss => c.hasHealthSamples ? '${s.decimal(c.lossPercent)}%' : '—',
                  }, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          if (!c.isConnected)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Text(s.pick('نمودار پس از اتصال فعال می‌شود', 'Connect to view live activity'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.muted))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
        child: Row(children: [
          for (final m in GraphMetric.values) ...[
            if (m != GraphMetric.usage) const TabDivider(),
            Expanded(child: GraphTab(
              active: metric == m,
              label: switch (m) {
                GraphMetric.usage => s.usage,
                GraphMetric.latency => s.latency,
                GraphMetric.loss => s.loss,
              },
              onTap: () => setState(() => metric = m),
            )),
          ],
        ]),
      ),
    ]);
  }
}

class _LiveSpeeds extends StatelessWidget {
  const _LiveSpeeds({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.trafficRevision,
      builder: (context, revision, child) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: _SpeedValue(
                icon: Icons.arrow_downward_rounded,
                label: strings.liveDownload,
                value: controller.trafficKnown
                    ? strings.rate(controller.downlinkRate)
                    : strings.unknown,
              ),
            ),
            Container(width: 1, height: 30, color: AppColors.border),
            Expanded(
              child: _SpeedValue(
                icon: Icons.arrow_upward_rounded,
                label: strings.liveUpload,
                value: controller.trafficKnown
                    ? strings.rate(controller.uplinkRate)
                    : strings.unknown,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedValue extends StatelessWidget {
  const _SpeedValue({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: AppColors.mintDeep),
            const SizedBox(width: 4),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.muted))),

          ],
        ),
        const SizedBox(height: 2),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
      ],
    );
  }
}

class _SessionLine extends StatelessWidget {
  const _SessionLine({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.connectedClock,
      builder: (context, seconds, _) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.timer_outlined, size: 14, color: AppColors.muted),
            const SizedBox(width: 5),
            Text(
              strings.duration(Duration(seconds: seconds)),
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
            const SizedBox(width: 14),
            const Icon(Icons.swap_vert_rounded, size: 14, color: AppColors.muted),
            const SizedBox(width: 5),
            Text(
              strings.bytes(controller.sessionBytes),
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
            ),
          ],
        );
      },
    );
  }
}

class _SmartCard extends StatelessWidget {
  const _SmartCard({
    required this.controller,
    required this.strings,
    required this.onOpenLocations,
  });

  final VpnController controller;
  final AppStrings strings;
  final VoidCallback onOpenLocations;

  @override
  Widget build(BuildContext context) {
    final automatic = controller.isAutomatic;
    final recommended = controller.recommendedServer;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.softMint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: AppColors.mintDeep,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  strings.smartTitle,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
              if (recommended != null && automatic)
                DelayText(
                  milliseconds: controller.delayOf(recommended),
                  strings: strings,
                  fontSize: 12,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            strings.smartBody,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.6,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _ChoiceChip(
                  label: strings.automatic,
                  active: automatic,
                  onTap: () => controller.selectServer(null),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ChoiceChip(
                  label: strings.manualChoice,
                  active: !automatic,
                  onTap: onOpenLocations,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: active,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.ink : AppColors.section,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : AppColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickLocationRow extends StatelessWidget {
  const _QuickLocationRow({
    required this.server,
    required this.delay,
    required this.strings,
    required this.favorite,
    required this.onTap,
    required this.onFavorite,
  });

  final ServerInfo server;
  final int delay;
  final AppStrings strings;
  final bool favorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(
            children: [
              FlagBadge(server: server, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      countryName(server.countryCode, strings.language),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      strings.server(server.number),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              DelayText(milliseconds: delay, strings: strings, fontSize: 12),
              IconButton(
                onPressed: onFavorite,
                tooltip: strings.favorites,
                icon: Icon(
                  favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 20,
                  color: favorite ? AppColors.mintDeep : AppColors.star,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final cards = [
      (
        strings.today,
        strings.bytes(controller.dataFor(StatsPeriod.today)),
        AppColors.softCyan,
        Icons.data_usage_rounded,
      ),
      (
        strings.thisMonth,
        strings.bytes(controller.dataFor(StatsPeriod.month)),
        AppColors.softMint,
        Icons.calendar_month_rounded,
      ),
      (
        strings.successfulConnections,
        strings.digits(controller.successfulConnections),
        AppColors.softPurple,
        Icons.link_rounded,
      ),
    ];
    return Row(
      children: [
        for (var index = 0; index < cards.length; index++) ...[
          if (index > 0) const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              decoration: BoxDecoration(
                color: cards[index].$3,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(cards[index].$4, size: 17, color: AppColors.muted),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      cards[index].$2,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    cards[index].$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ReconnectBanner extends StatelessWidget {
  const _ReconnectBanner({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.softAmber,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Color(0xFFD99A18),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${strings.reconnecting} · '
              '${strings.reconnectAttempt(controller.reconnectAttempt, 5)}',
              style: const TextStyle(fontSize: 11.5, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.updates, required this.strings});

  final UpdateController updates;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final version = updates.manifest?.latest.toString() ?? '';
    final notes = updates.manifest?.notes(strings.isFa) ?? '';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: AppColors.softCyan,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.cyan.withValues(alpha: 0.28),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.new_releases_rounded,
              size: 18,
              color: AppColors.cyan,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.updateAvailableTitle(version),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  notes.trim().isEmpty
                      ? strings.updateNotesTitle
                      : notes.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => showUpdateSheet(context, updates, strings),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.cyan,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
              textStyle: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: Text(strings.viewUpdate),
          ),
          IconButton(
            onPressed: updates.dismissBanner,
            tooltip: strings.later,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            icon: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLocations extends StatelessWidget {  const _EmptyLocations({required this.strings, required this.controller});

  final AppStrings strings;
  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
              Icons.public_off_rounded,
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
        ],
      ),
    );
  }
}
