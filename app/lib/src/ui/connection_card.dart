import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';

import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../vpn_controller.dart';
import 'widgets.dart';

enum GraphMetric { usage, latency, loss }

/// Gradient header with the connection state, metric tabs and the live graph.
class ConnectionHeaderCard extends StatefulWidget {
  const ConnectionHeaderCard({
    super.key,
    required this.controller,
    required this.strings,
    required this.onCopy,
  });

  final VpnController controller;
  final AppStrings strings;
  final VoidCallback onCopy;

  @override
  State<ConnectionHeaderCard> createState() => _ConnectionHeaderCardState();
}

class _ConnectionHeaderCardState extends State<ConnectionHeaderCard> {
  GraphMetric _metric = GraphMetric.usage;

  String _subtitle() {
    final controller = widget.controller;
    final strings = widget.strings;
    if (!controller.isConnected && !controller.isTransitioning) {
      return strings.tapToConnect;
    }
    final server = controller.activeServer;
    if (server == null) return strings.tapToConnect;
    return '${countryName(server.countryCode, strings.language)} — '
        '${strings.server(server.number)}';
  }

  String _title() {
    final controller = widget.controller;
    final strings = widget.strings;
    if (controller.isTransitioning) {
      return controller.proxyState is ProxyStarting
          ? strings.connecting
          : strings.disconnecting;
    }
    return controller.isConnected
        ? strings.secureConnection
        : strings.notConnected;
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final controller = widget.controller;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.topRight,
          colors: [AppColors.gradientStart, AppColors.gradientEnd],
        ),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 20, 16, 12),
      child: Column(
        children: [
          Text(
            _title(),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            _subtitle(),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          MetricTabs(
            strings: strings,
            metric: _metric,
            onMetricChanged: (metric) => setState(() => _metric = metric),
            onShare: widget.onCopy,
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 118,
            width: double.infinity,
            child: _TrafficChart(
              usage: controller.usageSamples,
              latency: controller.latencySamples,
              loss: controller.lossSamples,
              metric: _metric,
              connected: controller.isConnected,
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered metric tabs with a reserved share action on the trailing side.
class MetricTabs extends StatelessWidget {
  const MetricTabs({
    super.key,
    required this.strings,
    required this.metric,
    required this.onMetricChanged,
    required this.onShare,
  });

  final AppStrings strings;
  final GraphMetric metric;
  final ValueChanged<GraphMetric> onMetricChanged;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 44),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                GraphTab(
                  label: strings.usage,
                  active: metric == GraphMetric.usage,
                  onTap: () => onMetricChanged(GraphMetric.usage),
                ),
                const TabDivider(),
                GraphTab(
                  label: strings.latency,
                  active: metric == GraphMetric.latency,
                  onTap: () => onMetricChanged(GraphMetric.latency),
                ),
                const TabDivider(),
                GraphTab(
                  label: strings.loss,
                  active: metric == GraphMetric.loss,
                  onTap: () => onMetricChanged(GraphMetric.loss),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 44,
            height: 44,
            child: IconButton(
              onPressed: onShare,
              tooltip: strings.copySummary,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              icon: const Icon(
                Icons.ios_share_rounded,
                size: 19,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrafficChart extends StatelessWidget {
  const _TrafficChart({
    required this.usage,
    required this.latency,
    required this.loss,
    required this.metric,
    required this.connected,
  });

  final List<int> usage;
  final List<int> latency;
  final List<double> loss;
  final GraphMetric metric;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TrafficPainter(
        usage: usage,
        latency: latency,
        loss: loss,
        metric: metric,
        connected: connected,
      ),
      size: Size.infinite,
    );
  }
}

class _TrafficPainter extends CustomPainter {
  _TrafficPainter({
    required this.usage,
    required this.latency,
    required this.loss,
    required this.metric,
    required this.connected,
  });

  final List<int> usage;
  final List<int> latency;
  final List<double> loss;
  final GraphMetric metric;
  final bool connected;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    if (width <= 0 || height <= 0) return;

    final count = math.max(usage.length, 1);
    final slot = width / count;
    final barWidth = math.min(3.2, slot * 0.26);
    final baseline = height;

    final latencyCount = math.min(latency.length, count);
    final lossCount = math.min(loss.length, count);

    // Latency bars (cyan) and loss bars (pink), bottom aligned.
    for (var index = 0; index < count; index++) {
      final center = slot * index + slot / 2;
      if (index < latencyCount) {
        final value = latency[index].clamp(0, 900);
        final ratio = value / 900;
        final barHeight = connected ? 4 + ratio * height * 0.5 : 2.0;
        final paint = Paint()
          ..color = AppColors.cyan.withValues(
            alpha: metric == GraphMetric.latency ? 0.95 : 0.35,
          );
        _bar(
          canvas,
          center - barWidth - 1,
          baseline,
          barHeight,
          barWidth,
          paint,
        );
      }
      if (index < lossCount) {
        final value = loss[index].clamp(0, 100);
        final ratio = value / 100;
        final barHeight = connected ? 3 + ratio * height * 0.32 : 1.5;
        final paint = Paint()
          ..color = AppColors.pink.withValues(
            alpha: metric == GraphMetric.loss ? 0.95 : 0.35,
          );
        _bar(canvas, center + 1, baseline, barHeight, barWidth, paint);
      }
    }

    // Usage line (mint), drawn as a stepped line like the reference.
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = AppColors.mint.withValues(
        alpha: metric == GraphMetric.usage ? 0.98 : 0.35,
      );

    if (usage.isEmpty) {
      final muted = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.mint.withValues(alpha: 0.25);
      canvas.drawLine(
        Offset(0, height * 0.46),
        Offset(width, height * 0.46),
        muted,
      );
      return;
    }

    var maxUsage = 1;
    for (final sample in usage) {
      if (sample > maxUsage) maxUsage = sample;
    }
    final path = Path();
    double? previousY;
    for (var index = 0; index < usage.length; index++) {
      final x = slot * index + slot / 2;
      final ratio = (usage[index] / maxUsage).clamp(0.0, 1.0);
      final y = height * 0.64 - ratio * height * 0.44;
      if (index == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, previousY ?? y);
        path.lineTo(x, y);
      }
      previousY = y;
    }
    canvas.drawPath(path, linePaint);
  }

  void _bar(
    Canvas canvas,
    double x,
    double baseline,
    double barHeight,
    double barWidth,
    Paint paint,
  ) {
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, baseline - barHeight, barWidth, barHeight),
      const Radius.circular(2),
    );
    canvas.drawRRect(rect, paint);
  }

  @override
  bool shouldRepaint(_TrafficPainter oldDelegate) {
    return oldDelegate.metric != metric ||
        oldDelegate.connected != connected ||
        oldDelegate.usage.length != usage.length ||
        oldDelegate.latency.length != latency.length ||
        oldDelegate.loss.length != loss.length ||
        (usage.isNotEmpty && oldDelegate.usage.last != usage.last) ||
        (latency.isNotEmpty && oldDelegate.latency.last != latency.last) ||
        (loss.isNotEmpty && oldDelegate.loss.last != loss.last);
  }
}
