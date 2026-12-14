import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../errors.dart';
import '../i18n/app_strings.dart';
import '../aether_core.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../update/update_controller.dart';
import '../vpn_controller.dart';
import 'core_options.dart';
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
    final c = controller, s = strings;
    final error = c.error;
    final route = c.isConnected ? c.activeServer : c.selectedServer;
    final routeName = c.isChain
        ? c.chainPath
        : c.isLocalProxyCore
        ? c.localProxyLabel
        : route == null
        ? s.automatic
        : route.countryCode.isEmpty
        ? route.tag
        : '${route.flag} ${countryName(route.countryCode, s.language)} #${s.digits(route.number)}';
    final unconfirmed =
        c.isConnected &&
        c.core == CoreKind.singbox &&
        c.isAutomatic &&
        !c.routeConfirmed;
    final status = c.choosing
        ? s.pick('در حال بررسی مسیرها…', 'Testing routes…')
        : unconfirmed
        ? s.pick('مسیر تأیید نشد', 'Route unverified')
        : c.isConnected
        ? s.connected
        : c.isTransitioning
        ? s.connecting
        : s.disconnected;
    return ColoredBox(
      color: _paper,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          Material(
            child: Ink(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFC1DDF3), Color(0xFFD4CFF0)],
                ),
              ),
              child: InkWell(
                onTap: c.isLocalProxyCore ? onOpenSettings : onOpenLocations,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Column(
                    children: [
                      _line('$status · ${coreTitle(c.core, s)}', bold: true),
                      const SizedBox(height: 3),
                      ValueListenableBuilder<int>(
                        valueListenable: c.connectedClock,
                        builder: (_, tick, child) => Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.home_rounded,
                              size: 15,
                              color: Color(0xFF373742),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: _line(routeName, muted: true, bold: true),
                            ),
                            _line(
                              ' | ${s.duration(Duration(seconds: c.connectedSeconds))}',
                              muted: true,
                              bold: true,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (c.choosing || c.fetching)
            const LinearProgressIndicator(minHeight: 2),
          if (controller.isReconnecting)
            _ReconnectBanner(controller: controller, strings: strings),
          if (updates.updateAvailable && !updates.dismissed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _UpdateBanner(updates: updates, strings: strings),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ErrorBanner(
                message: strings.errorMessage(error),
                onDismiss: controller.clearError,
                onRetry: switch (error.kind) {
                  AppErrorKind.nodeSelect when unconfirmed =>
                    () => c.chooseWorking(),
                  AppErrorKind.coreUnavailable ||
                  AppErrorKind.chainIncomplete => onOpenSettings,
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
          _Graph(c, s),
          ValueListenableBuilder<int>(
            valueListenable: c.trafficRevision,
            builder: (_, tick, child) => Material(
              color: Colors.white,
              child: Column(
                children: [
                  _ConnectionRow(
                    icon: switch (c.networkType) {
                      'mobile' => Icons.signal_cellular_alt,
                      'ethernet' => Icons.settings_ethernet,
                      'none' => Icons.signal_wifi_off,
                      _ => Icons.wifi_rounded,
                    },
                    color: const Color(0xFF5FD4F1),
                    title: s.networkName(c.networkType),
                    subtitle: s.pick('شبکهٔ دستگاه', 'Device network'),
                    details: c.isConnected && c.trafficKnown
                        ? '▼ ${s.rate(c.downlinkRate)}  ▲ ${s.rate(c.uplinkRate)}'
                        : '—',
                    delay: c.isConnected ? c.activeDelay : 0,
                    onTap: onOpenSettings,
                  ),
                  for (final (core, icon, color) in const [
                    (
                      CoreKind.singbox,
                      Icons.settings_ethernet_rounded,
                      0xFF8324D7,
                    ),
                    (
                      CoreKind.aether,
                      Icons.public_rounded,
                      0xFF4CC9F0,
                    ),
                    (CoreKind.tor, Icons.hub_outlined, 0xFFED74AE),
                    (CoreKind.psiphon, Icons.sensors_rounded, 0xFFF3A65D),
                  ])
                    _ConnectionRow(
                      icon: icon,
                      color: Color(color),
                      title: coreTitle(core, s),
                      subtitle: c.core == core
                          ? s.pick('هستهٔ انتخابی', 'Selected core')
                          : core == CoreKind.aether && !c.aetherAvailable
                          ? s.pick('در دسترس نیست', 'Unavailable')
                          : s.pick('انتخاب هسته', 'Tap to select'),
                      selected: c.core == core,
                      details: c.core == core && c.isConnected
                          ? s.delay(c.activeDelay)
                          : core == CoreKind.tor
                          ? c.bridges.mode
                          : core == CoreKind.psiphon
                          ? c.psi.mode.name
                          : core == CoreKind.aether
                          ? switch (c.aetherOptions.protocol) {
                              AetherProtocol.masque => 'MASQUE',
                              AetherProtocol.wireguard => 'WireGuard',
                              AetherProtocol.gool => 'gool',
                              AetherProtocol.mim => 'MiM',
                            }
                          : core == CoreKind.singbox && c.isConnected
                          ? c.activeEngine
                          : core == c.core && c.supportsFeeds
                          ? c.source?.name ?? 'arsalanConfs'
                          : '—',
                      delay: c.core == core && c.isConnected
                          ? c.activeDelay
                          : 0,
                      onTap: () {
                        if (c.core == core) {
                          onOpenSettings();
                        } else if (c.isConnected ||
                            core == CoreKind.aether && !c.aetherAvailable) {
                          pickCore(context, c, s);
                        } else {
                          c.setCore(core);
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              s.pick(
                'برای تغییر هسته روی ردیف آن بزنید.',
                'Tap a row to change your VPN core.',
              ),
              style: const TextStyle(fontSize: 12, color: _gray),
            ),
          ),
          Wrap(
            children: [
              _link(s.coreLabel, context, () => pickCore(context, c, s)),
              _link(
                c.supportsFeeds
                    ? s.pick('اشتراک‌ها', 'Subscriptions')
                    : c.usesTor
                    ? s.pick('پل‌های تور', 'Tor bridges')
                    : c.usesPsiphon && c.psiphonSupported
                    ? s.pick('تنظیمات سایفون', 'Psiphon settings')
                    : s.settingsTab,
                context,
                () {
                  if (c.canEditChain && !c.supportsFeeds && c.usesPsiphon && c.psiphonSupported) {
                    editCore(context, c, s, 'psi');
                  } else if (!c.canEditChain || !c.supportsFeeds && !c.usesTor) {
                    onOpenSettings();
                  } else {
                    editCore(context, c, s, c.supportsFeeds ? 'feeds' : 'tor');
                  }
                },
              ),
            ],
          ),
          _Activity(c, s, onOpenLocations, onOpenSettings),
        ],
      ),
    );
  }
}

const _paper = Color(0xFFEFEFF4),
    _gray = Color(0xFF66666F),
    _blue = Color(0xFF4AADE8);
Widget _line(
  String text, {
  bool bold = false,
  bool muted = false,
  double size = 12,
}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: TextStyle(
    fontSize: size,
    height: 1.45,
    fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
    color: muted ? _gray : const Color(0xFF27272D),
  ),
);
Widget _link(String label, BuildContext context, VoidCallback action) => TextButton(
  onPressed: action,
  style: TextButton.styleFrom(
    foregroundColor: const Color(0xFF167CBF),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    minimumSize: const Size(0, 40),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  ),
  child: Text(
    // The chevron has to point the way the language reads.
    '$label ${Directionality.of(context) == TextDirection.rtl ? '«' : '»'}',
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
  ),
);

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.details,
    required this.delay,
    required this.onTap,
    this.selected = false,
  });
  final IconData icon;
  final Color color;
  final String title, subtitle, details;
  final int delay;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      margin: const EdgeInsetsDirectional.only(start: 16),
      padding: const EdgeInsetsDirectional.fromSTEB(0, 5, 16, 5),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFD6D6DB))),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 19,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white, size: 25),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: _line(title, bold: true)),
                    if (selected)
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 15,
                        color: AppColors.mintDeep,
                      ),
                    const SizedBox(width: 5),
                    for (final limit in [100000, 500, 180])
                      Icon(
                        Icons.star_rounded,
                        size: 17,
                        color: delay > 0 && delay <= limit
                            ? _gray
                            : const Color(0xFFD9D9DD),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: _line(subtitle, muted: true, size: 11.5),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      flex: 5,
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _line(details, muted: true, size: 11.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _tabs(List<String> labels, int active, ValueChanged<int> select) =>
    FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0)
              Container(height: 15, width: 1, color: const Color(0xFFABABB3)),
            Semantics(
              selected: active == i,
              button: true,
              child: InkWell(
                onTap: () => select(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 6,
                  ),
                  child: _line(
                    labels[i].toUpperCase(),
                    muted: i != active,
                    bold: true,
                    size: 11.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

class _Graph extends StatefulWidget {
  const _Graph(this.c, this.s);
  final VpnController c;
  final AppStrings s;
  @override
  State<_Graph> createState() => _GraphState();
}

class _GraphState extends State<_Graph> {
  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final c = widget.c, s = widget.s;
    return Material(
      color: _paper,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: _tabs(
              [
                s.pick('شبکه', 'Networks'),
                s.pick('ترافیک', 'Traffic'),
                s.latency,
                s.pick('خطا', 'Loss'),
                s.pick('دانلود', 'Down'),
                s.pick('آپلود', 'Up'),
              ],
              tab,
              (value) => setState(() => tab = value),
            ),
          ),
          ValueListenableBuilder<int>(
            valueListenable: c.graphRevision,
            builder: (_, tick, child) {
              final down = c.downSamples, up = c.upSamples;
              final values = switch (tab) {
                2 => c.latencySamples,
                3 => c.lossSamples,
                4 => down,
                5 => up,
                _ => c.usageSamples,
              };
              final label = !c.isConnected
                  ? '—'
                  : switch (tab) {
                      2 => s.delay(c.activeDelay),
                      3 =>
                        c.hasHealthSamples
                            ? '${s.decimal(c.lossPercent)}%'
                            : '—',
                      1 => s.bytes(c.sessionBytes),
                      4 => s.rate(c.downlinkRate),
                      5 => s.rate(c.uplinkRate),
                      _ =>
                        '${s.decimal((c.downlinkRate + c.uplinkRate) * 8 / 1000000)} Mbps',
                    };
              return SizedBox(
                height: 90,
                width: double.infinity,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _Samples(
                            values.map((n) => n.toDouble()).toList(),
                            down,
                            up,
                            tab == 0,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 30,
                      top: 0,
                      child: _line(label, bold: true),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Samples extends CustomPainter {
  const _Samples(this.values, this.down, this.up, this.bars);
  final List<double> values;
  final List<int> down, up;
  final bool bars;
  @override
  void paint(Canvas canvas, Size size) {
    final floor = size.height - 12;
    final paint = Paint()
      ..strokeWidth = 1
      ..color = const Color(0xFFDBDBE2);
    canvas.drawLine(Offset(0, floor), Offset(size.width, floor), paint);
    if (values.isEmpty) return;
    final peak = math.max(1.0, values.reduce(math.max));
    final step = (size.width - 14) / 27;
    var last = Offset(6.0, floor);
    paint.strokeCap = StrokeCap.round;
    for (var i = 0; i < values.length; i++) {
      final x = 6 + step * (28 - values.length + i);
      final point = Offset(x, floor - values[i] / peak * 52);
      if (bars) {
        var j = 0;
        for (final (n, color) in [
          (down[i], 0xFF53D5EE),
          (up[i], 0xFFAE48C8),
          (down[i] + up[i], 0xFFF2A054),
        ]) {
          final dx = x - 3.5 + j++ * 3.5;
          canvas.drawLine(
            Offset(dx, floor),
            Offset(dx, floor - n / peak * 21),
            paint
              ..strokeWidth = 3
              ..color = Color(color),
          );
        }
      }
      paint
        ..strokeWidth = 1.9
        ..color = const Color(0xFF63DEA0);
      if (i != 0) {
        canvas.drawLine(last, Offset(x, last.dy), paint);
        canvas.drawLine(Offset(x, last.dy), point, paint);
      }
      last = point;
    }
    canvas.drawCircle(last, 4.2, paint..color = Colors.black87);
    canvas.drawCircle(last, 3, paint..color = Colors.white);
    canvas.drawCircle(last, 2, paint..color = Colors.black87);
  }

  @override
  bool shouldRepaint(_Samples oldDelegate) => true;
}

class _Activity extends StatefulWidget {
  const _Activity(this.c, this.s, this.locations, this.settings);
  final VpnController c;
  final AppStrings s;
  final VoidCallback locations, settings;
  @override
  State<_Activity> createState() => _ActivityState();
}

class _ActivityState extends State<_Activity> {
  int period = 0;
  Widget row(
    IconData icon,
    String name,
    String value,
    VoidCallback? action, {
    String? subtitle,
  }) => Material(
    color: Colors.white,
    child: InkWell(
      onTap: action,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFD4D4D9))),
        ),
        child: Row(
          children: [
            Container(
              width: 29,
              height: 29,
              decoration: BoxDecoration(
                color: _blue,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, color: Colors.white, size: 21),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(name),
                  if (subtitle != null) _line(subtitle, muted: true, size: 11),
                ],
              ),
            ),
            Flexible(fit: FlexFit.loose, child: _line(value, muted: true)),
            if (action != null)
              const Icon(
                Icons.chevron_right,
                size: 19,
                color: Color(0xFFB7B7BD),
              ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final s = widget.s, c = widget.c;
    return Column(
      children: [
        const SizedBox(height: 10),
        _line(s.pick('اتصال‌ها', 'Connections'), bold: true),
        _line(
          '${s.digits(c.isConnected ? 1 : 0)} ${s.pick("فعال", "ACTIVE")}  |  ${s.digits(c.successfulConnections)} ${s.pick("موفق", "SUCCESSFUL")}',
          muted: true,
          bold: true,
        ),
        const SizedBox(height: 14),
        row(
          Icons.video_camera_front_outlined,
          c.verifying
              ? s.checking
              : s.pick('آزمون اتصال HTTPS', 'Run HTTPS connection test'),
          c.verifyError != null
              ? s.checkFailed
              : c.lastVerifyMs > 0
              ? s.delay(c.lastVerifyMs)
              : '',
          c.verifying || c.isChain && !c.isConnected ? null : c.checkConnection,
          subtitle: c.isConnected
              ? s.pick('بررسی مسیر فعال', 'Check the active route')
              : s.pick('بررسی دسترسی اینترنت', 'Test internet access'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            s.pick(
              'ستاره‌ها تأخیر مسیر فعال را نشان می‌دهند. خطا بر اساس درخواست‌های ناموفق است.',
              'Stars reflect route latency. Loss measures failed test requests.',
            ),
            style: const TextStyle(color: _gray, fontSize: 11.5),
          ),
        ),
        _line(s.statsTab, bold: true),
        _tabs(
          [s.today, s.pick('هفته', 'Week'), s.thisMonth, s.allTime],
          period,
          (value) => setState(() => period = value),
        ),
        const SizedBox(height: 6),
        ValueListenableBuilder<int>(
          valueListenable: c.trafficRevision,
          builder: (_, tick, child) {
            final total = switch (period) {
              1 => c.weekBytes,
              2 => c.dataFor(StatsPeriod.month),
              3 => c.dataFor(StatsPeriod.all),
              _ => c.dataFor(StatsPeriod.today),
            };
            return Column(
              children: [
                row(
                  Icons.data_usage,
                  s.pick('مصرف دوره', 'Period traffic'),
                  s.bytes(total),
                  null,
                ),
                row(
                  Icons.swap_horiz_rounded,
                  s.pick('اتصال فعلی', 'Current session'),
                  s.bytes(c.sessionBytes),
                  null,
                ),
                row(
                  Icons.lock_rounded,
                  s.latency,
                  s.delay(c.isConnected ? c.activeDelay : 0),
                  widget.locations,
                ),
                row(
                  Icons.arrow_downward_rounded,
                  s.pick('دانلود این اتصال', 'Session download'),
                  s.bytes(c.receivedBytes),
                  null,
                ),
                row(
                  Icons.arrow_upward_rounded,
                  s.pick('آپلود این اتصال', 'Session upload'),
                  s.bytes(c.sentBytes),
                  null,
                ),
              ],
            );
          },
        ),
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
        border: Border.all(color: AppColors.cyan.withValues(alpha: 0.28)),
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
          Flexible(
            child: TextButton(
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
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(strings.viewUpdate, maxLines: 1),
              ),
            ),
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
