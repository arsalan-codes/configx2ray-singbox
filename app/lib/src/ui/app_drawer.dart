import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../i18n/language.dart';
import '../i18n/locale_controller.dart';
import '../theme.dart';
import '../vpn_controller.dart';

/// Side menu: language switch, server refresh and about. No config surface.
class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key, required this.controller, required this.locale});

  final VpnController controller;
  final LocaleController locale;

  void _showAbout(BuildContext context, AppStrings strings) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          strings.about,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strings.aboutBody,
              style: const TextStyle(fontSize: 13, height: 1.8),
            ),
            const SizedBox(height: 14),
            Text(
              '${strings.version} 0.2.0',
              style: const TextStyle(fontSize: 12, color: AppColors.faint),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = locale.strings;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final forwardChevron = rtl
        ? Icons.chevron_left_rounded
        : Icons.chevron_right_rounded;
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsetsDirectional.fromSTEB(20, 22, 20, 20),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppColors.gradientStart, AppColors.gradientEnd],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.shield_rounded,
                      color: AppColors.mintDeep,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    strings.appName,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    strings.tagline,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                children: [
                  Text(
                    strings.languageLabel.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: AppColors.faint,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _LanguageOption(
                          label: strings.persian,
                          selected: locale.isPersian,
                          onTap: () => locale.setLanguage(AppLanguage.fa),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LanguageOption(
                          label: strings.english,
                          selected: !locale.isPersian,
                          onTap: () => locale.setLanguage(AppLanguage.en),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.refresh_rounded, size: 22),
                    title: Text(
                      controller.fetching
                          ? strings.refreshing
                          : strings.refreshServers,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      '${strings.lastUpdate}: ${strings.ago(controller.updatedAt)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.faint,
                      ),
                    ),
                    trailing: controller.fetching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            forwardChevron,
                            size: 20,
                            color: AppColors.faint,
                          ),
                    onTap: controller.fetching
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            controller.refresh();
                          },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.info_outline_rounded, size: 22),
                    title: Text(
                      strings.about,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    trailing: Icon(
                      forwardChevron,
                      size: 20,
                      color: AppColors.faint,
                    ),
                    onTap: () => _showAbout(context, strings),
                  ),
                  const Divider(height: 1),
                  const SizedBox(height: 16),
                  Text(
                    strings.updateNote,
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.7,
                      color: AppColors.faint,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Row(
                children: [
                  Text(
                    '${strings.version} 0.2.0',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.faint,
                    ),
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: AppColors.faint,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.softMint : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(
          color: selected ? AppColors.mint : AppColors.border,
          width: selected ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AppColors.mintDeep : AppColors.ink,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.check_circle_rounded,
                  size: 15,
                  color: AppColors.mintDeep,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
