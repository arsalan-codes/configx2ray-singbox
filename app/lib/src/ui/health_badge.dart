import 'package:flutter/material.dart';

import '../health.dart';
import '../i18n/app_strings.dart';
import '../theme.dart';

String healthLabelText(AppStrings strings, HealthLabel label) =>
    switch (label) {
      HealthLabel.excellent => strings.qualityExcellent,
      HealthLabel.good => strings.qualityGood,
      HealthLabel.fair => strings.qualityFair,
      HealthLabel.poor => strings.qualityPoor,
      HealthLabel.unknown => strings.qualityUnknown,
    };

Color healthColor(HealthLabel label) => switch (label) {
  HealthLabel.excellent => AppColors.mintDeep,
  HealthLabel.good => AppColors.cyan,
  HealthLabel.fair => const Color(0xFFD99A18),
  HealthLabel.poor => AppColors.danger,
  HealthLabel.unknown => AppColors.faint,
};

/// Text + colored dot, used on the dashboard and server sheets.
class HealthBadge extends StatelessWidget {
  const HealthBadge({
    super.key,
    required this.label,
    required this.strings,
    this.showLabel = true,
  });

  final HealthLabel label;
  final AppStrings strings;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final color = healthColor(label);
    return Semantics(
      label: healthLabelText(strings, label),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          if (showLabel) ...[
            const SizedBox(width: 5),
            Text(
              healthLabelText(strings, label),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
