import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../theme.dart';

const _badgeTints = [
  AppColors.softCyan,
  AppColors.softPink,
  AppColors.softMint,
  AppColors.softPurple,
  AppColors.softAmber,
];

Color tintFor(String seed) {
  final sum = seed.codeUnits.fold<int>(0, (value, unit) => value + unit);
  return _badgeTints[sum % _badgeTints.length];
}

/// Light gray, full-width band used as a section divider, like the reference.
class SectionBand extends StatelessWidget {
  const SectionBand({
    super.key,
    required this.title,
    this.subtitle,
    this.child,
    this.onTap,
    this.showChevron = false,
  });

  final String title;
  final String? subtitle;
  final Widget? child;
  final VoidCallback? onTap;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(48, 16, 48, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
            ),
          ],
          if (child != null) ...[const SizedBox(height: 10), child!],
        ],
      ),
    );

    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.section,
        border: Border(
          top: BorderSide(color: AppColors.border),
          bottom: BorderSide(color: AppColors.border),
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: double.infinity,
            child: onTap == null
                ? content
                : Material(
                    color: Colors.transparent,
                    child: InkWell(onTap: onTap, child: content),
                  ),
          ),
          if (showChevron)
            PositionedDirectional(
              end: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: Icon(
                  Directionality.of(context) == TextDirection.rtl
                      ? Icons.chevron_left_rounded
                      : Icons.chevron_right_rounded,
                  color: AppColors.faint,
                  size: 24,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Circular flag avatar with a soft tint from the reference palette.
class FlagBadge extends StatelessWidget {
  const FlagBadge({
    super.key,
    required this.server,
    this.size = 52,
    this.selected = false,
  });

  final ServerInfo server;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      // The country name is announced by the row itself; the flag emoji would
      // otherwise be read as a run of unrelated regional-indicator letters.
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: tintFor(
            server.countryCode.isEmpty ? server.tag : server.countryCode,
          ),
          shape: BoxShape.circle,
          border: selected
              ? Border.all(color: AppColors.mint, width: 1.6)
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          server.flag,
          style: TextStyle(fontSize: size * 0.42),
          textDirection: TextDirection.ltr,
        ),
      ),
    );
  }
}

/// Three gray stars, filled according to the measured latency.
class DelayStars extends StatelessWidget {
  const DelayStars({super.key, required this.delay, this.size = 12});

  final int delay;
  final double size;

  int get _level {
    if (delay <= 0) return 0;
    if (delay < 250) return 3;
    if (delay < 600) return 2;
    return 1;
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      // Three stars are decoration; the row's own text carries the latency.
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < 3; index++)
            Icon(
              index < _level ? Icons.star_rounded : Icons.star_outline_rounded,
              size: size,
              color: AppColors.star,
            ),
        ],
      ),
    );
  }
}

/// Latency value with a small down arrow, colored by quality.
class DelayText extends StatelessWidget {
  const DelayText({
    super.key,
    required this.milliseconds,
    required this.strings,
    this.fontSize = 12,
  });

  final int milliseconds;
  final AppStrings strings;
  final double fontSize;

  Color get _color {
    if (milliseconds <= 0) return AppColors.faint;
    if (milliseconds < 250) return AppColors.mintDeep;
    if (milliseconds < 600) return const Color(0xFFD99A18);
    return AppColors.danger;
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (milliseconds > 0)
          Icon(
            Icons.arrow_drop_down_rounded,
            size: fontSize + 5,
            color: _color,
          ),
        Text(
          strings.delay(milliseconds),
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w500,
            color: _color,
          ),
        ),
      ],
    );
  }
}

/// White server row with a flag, a location and a latency column.
class ServerRow extends StatelessWidget {
  const ServerRow({
    super.key,
    required this.server,
    required this.strings,
    required this.delay,
    this.badge,
    this.selected = false,
    this.onTap,
    this.showStars = true,
    this.showChevron = false,
    this.colorSeed,
  });

  final ServerInfo server;
  final AppStrings strings;
  final int delay;
  final String? badge;
  final bool selected;
  final VoidCallback? onTap;
  final bool showStars;
  final bool showChevron;
  final String? colorSeed;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final subtitle = StringBuffer();
    if (badge != null && badge!.isNotEmpty) {
      subtitle.write(badge);
      subtitle.write(' • ');
    }
    subtitle.write(strings.server(server.number));

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              FlagBadge(server: server, selected: selected),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      countryName(server.countryCode, strings.language),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle.toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: badge != null
                            ? AppColors.muted
                            : AppColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showStars) ...[
                    DelayStars(delay: delay),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DelayText(
                        milliseconds: delay,
                        strings: strings,
                        fontSize: 12.5,
                      ),
                      if (showChevron)
                        Icon(
                          rtl
                              ? Icons.chevron_left_rounded
                              : Icons.chevron_right_rounded,
                          size: 18,
                          color: AppColors.faint,
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Colored icon square used by the statistics rows.
class StatRow extends StatelessWidget {
  const StatRow({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: AppColors.ink,
                  ),
                ),
              ),
              Text(
                value,
                style: const TextStyle(fontSize: 14, color: AppColors.muted),
              ),
              const SizedBox(width: 4),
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

/// Inline error card shown under the header.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner({
    super.key,
    required this.message,
    required this.onDismiss,
    this.onRetry,
    this.retryLabel,
  });

  final String message;
  final VoidCallback onDismiss;
  final VoidCallback? onRetry;
  final String? retryLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.dangerSoft,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 10),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.danger,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: Color(0xFF8E2A34),
              ),
            ),
          ),
          if (onRetry != null && retryLabel != null)
            Flexible(
              child: TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                // Long labels in Persian at large text scales must shrink
                // instead of pushing the close button off the row.
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(retryLabel!)),
              ),
            ),
          IconButton(
            onPressed: onDismiss,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.close_rounded, size: 18),
            color: const Color(0xFF8E2A34),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// Thin vertical divider used between metric and period tabs.
class TabDivider extends StatelessWidget {
  const TabDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: const Color(0xFFC3C9D0),
    );
  }
}

/// Small label used for tabs such as Usage | Latency | Loss.
class GraphTab extends StatelessWidget {
  const GraphTab({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    this.color,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? AppColors.mintDeep : AppColors.faint,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ),
    );
  }
}
