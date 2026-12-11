import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../theme.dart';

enum GraphMetric { usage, latency, loss }

/// Live traffic graph used on the statistics tab.
class TrafficChart extends StatelessWidget {
  const TrafficChart({
    super.key,
    required this.usage,
    required this.latency,
    required this.loss,
    required this.metric,
    required this.connected,
    this.height = 150,
  });

  final List<int> usage;
  final List<int> latency;
  final List<double> loss;
  final GraphMetric metric;
  final bool connected;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _TrafficPainter(
          usage: usage,
          latency: latency,
          loss: loss,
          metric: metric,
          connected: connected,
        ),
        size: Size.infinite,
      ),
    );
  }
}

/// Metric selector with a restrained pill background.
class MetricTabs extends StatelessWidget {
  const MetricTabs({
    super.key,
    required this.strings,
    required this.metric,
    required this.onChanged,
  });

  final AppStrings strings;
  final GraphMetric metric;
  final ValueChanged<GraphMetric> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _tab(context, strings.usage, GraphMetric.usage),
        const SizedBox(width: 8),
        _tab(context, strings.latency, GraphMetric.latency),
        const SizedBox(width: 8),
        _tab(context, strings.loss, GraphMetric.loss),
      ],
    );
  }

  Widget _tab(BuildContext context, String label, GraphMetric value) {
    final active = metric == value;
    return Semantics(
      button: true,
      selected: active,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => onChanged(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.softMint : AppColors.section,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? AppColors.mint.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? AppColors.mintDeep : AppColors.muted,
            ),
          ),
        ),
      ),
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

    // Quiet baseline grid.
    final grid = Paint()
      ..color = AppColors.border.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var row = 1; row <= 3; row++) {
      final y = height * row / 4;
      canvas.drawLine(Offset(0, y), Offset(width, y), grid);
    }

    final count = math.max(usage.length, 1);
    final slot = width / count;
    final barWidth = math.min(3.2, slot * 0.26);

    final latencyCount = math.min(latency.length, count);
    final lossCount = math.min(loss.length, count);

    for (var index = 0; index < count; index++) {
      final center = slot * index + slot / 2;
      if (index < latencyCount) {
        final value = latency[index].clamp(0, 900);
        final ratio = value / 900;
        final barHeight = connected ? 4 + ratio * height * 0.5 : 2.0;
        final paint = Paint()
          ..color = AppColors.cyan.withValues(
            alpha: metric == GraphMetric.latency ? 0.95 : 0.3,
          );
        _bar(canvas, center - barWidth - 1, height, barHeight, barWidth, paint);
      }
      if (index < lossCount) {
        final value = loss[index].clamp(0, 100);
        final ratio = value / 100;
        final barHeight = connected ? 3 + ratio * height * 0.32 : 1.5;
        final paint = Paint()
          ..color = AppColors.pink.withValues(
            alpha: metric == GraphMetric.loss ? 0.95 : 0.3,
          );
        _bar(canvas, center + 1, height, barHeight, barWidth, paint);
      }
    }

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = AppColors.mint.withValues(
        alpha: metric == GraphMetric.usage ? 0.98 : 0.3,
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
