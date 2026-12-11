import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../theme.dart';
import '../vpn_controller.dart';
import 'chart.dart';

/// Statistics tab: period totals plus the live traffic graph.
class StatsTab extends StatefulWidget {
  const StatsTab({super.key, required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  State<StatsTab> createState() => _StatsTabState();
}

class _StatsTabState extends State<StatsTab> {
  StatsPeriod _period = StatsPeriod.today;
  GraphMetric _metric = GraphMetric.usage;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final strings = widget.strings;
    final periodLabel = switch (_period) {
      StatsPeriod.today => strings.today,
      StatsPeriod.month => strings.thisMonth,
      StatsPeriod.all => strings.allTime,
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: _PeriodChip(
                label: strings.today,
                active: _period == StatsPeriod.today,
                onTap: () => setState(() => _period = StatsPeriod.today),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _PeriodChip(
                label: strings.thisMonth,
                active: _period == StatsPeriod.month,
                onTap: () => setState(() => _period = StatsPeriod.month),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _PeriodChip(
                label: strings.allTime,
                active: _period == StatsPeriod.all,
                onTap: () => setState(() => _period = StatsPeriod.all),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [AppColors.softCyan, AppColors.softPurple],
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${strings.dataEncrypted} · $periodLabel',
                style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
              const SizedBox(height: 6),
              Text(
                strings.bytes(controller.dataFor(_period)),
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              ValueListenableBuilder<int>(
                valueListenable: controller.trafficRevision,
                builder: (context, revision, child) => Row(
                  children: [
                    Expanded(
                      child: _MiniValue(
                        label: strings.received,
                        value: controller.trafficKnown
                            ? strings.bytes(controller.receivedBytes)
                            : strings.unknown,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _MiniValue(
                        label: strings.sent,
                        value: controller.trafficKnown
                            ? strings.bytes(controller.sentBytes)
                            : strings.unknown,
                      ),
                    ),
                    if (controller.isConnected) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          strings.connected,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.mintDeep,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<int>(
                valueListenable: controller.graphRevision,
                builder: (context, revision, child) => TrafficChart(
                  usage: controller.usageSamples,
                  latency: controller.latencySamples,
                  loss: controller.lossSamples,
                  metric: _metric,
                  connected: controller.isConnected,
                  height: 140,
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: MetricTabs(
                  strings: strings,
                  metric: _metric,
                  onChanged: (metric) => setState(() => _metric = metric),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _StatCard(
          icon: Icons.timer_rounded,
          color: AppColors.mint,
          title: strings.connectedTime,
          valueBuilder: (context) => ValueListenableBuilder<int>(
            valueListenable: controller.connectedClock,
            builder: (context, seconds, _) =>
                Text(strings.duration(Duration(seconds: seconds))),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _StatCard(
                icon: Icons.check_circle_rounded,
                color: AppColors.cyan,
                title: strings.successfulConnections,
                value: strings.digits(controller.successfulConnections),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatCard(
                icon: Icons.error_outline_rounded,
                color: AppColors.pink,
                title: strings.failedConnections,
                value: strings.digits(controller.failedConnections),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _StatCard(
          icon: Icons.swap_vert_rounded,
          color: const Color(0xFFD99A18),
          title: strings.sessionDataLabel,
          value: strings.bytes(controller.sessionBytes),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.section,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.verified_rounded,
                size: 18,
                color: AppColors.muted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  controller.lastVerifiedAt == null
                      ? strings.checkBody
                      : '${strings.lastChecked}: ${strings.ago(controller.lastVerifiedAt)}'
                            ' · ${controller.lastVerifyMs} ms',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PeriodChip extends StatelessWidget {
  const _PeriodChip({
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
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.ink : AppColors.section,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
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

class _MiniValue extends StatelessWidget {
  const _MiniValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
          ),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            value,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.color,
    required this.title,
    this.value,
    this.valueBuilder,
  }) : assert(value != null || valueBuilder != null);

  final IconData icon;
  final Color color;
  final String title;
  final String? value;

  /// Used by values that update on their own (the session clock), so the rest
  /// of the tab does not rebuild every second.
  final WidgetBuilder? valueBuilder;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 2),
                if (valueBuilder != null)
                  DefaultTextStyle(
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                      fontFamily: 'Vazirmatn',
                    ),
                    child: valueBuilder!(context),
                  )
                else
                  Text(
                    value!,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
