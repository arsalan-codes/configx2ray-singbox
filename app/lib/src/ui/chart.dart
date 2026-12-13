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

    final List<num> series = switch (metric) {
      GraphMetric.usage => usage,
      GraphMetric.latency => latency,
      GraphMetric.loss => loss,
    };
    if (!connected || series.isEmpty) return;
    final color = switch (metric) {
      GraphMetric.usage => AppColors.mintDeep,
      GraphMetric.latency => const Color(0xFF167DB6),
      GraphMetric.loss => const Color(0xFFCD477B),
    };
    final peak = metric == GraphMetric.loss ? 100.0 :
        math.max(1.0, series.reduce((a, b) => a > b ? a : b).toDouble());
    final step = width / math.max(series.length - 1, 1);
    final path = Path();
    var last = Offset.zero;
    for (var i = 0; i < series.length; i++) {
      final ratio = (series[i] / peak).clamp(0.0, 1.0);
      final x = series.length == 1 ? width : i * step;
      final y = (height - 8) - ratio * (height - 20);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      last = Offset(x, y);
    }
    final fill = Path.from(path)
      ..lineTo(width, height)
      ..lineTo(series.length == 1 ? width : 0, height)
      ..close();
    canvas.drawPath(fill, Paint()..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [color.withValues(alpha: .28), color.withValues(alpha: .03)],
    ).createShader(Offset.zero & size));
    canvas.drawPath(path, Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke);
    canvas.drawCircle(Offset(math.max(0.0, last.dx - 3), last.dy), 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrafficPainter oldDelegate) =>
      oldDelegate.metric != metric || oldDelegate.connected != connected ||
      oldDelegate.usage != usage || oldDelegate.latency != latency || oldDelegate.loss != loss;
}
