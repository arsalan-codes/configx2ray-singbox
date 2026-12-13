import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';

import '../events.dart';
import '../i18n/app_strings.dart';
import '../i18n/language.dart';
import '../i18n/locale_controller.dart';
import '../theme.dart';
import '../update/update_controller.dart';
import '../vpn_controller.dart';
import 'chain_panel.dart';
import 'core_options.dart';
import 'update_card.dart';

/// Settings: connection behaviour, language, data and diagnostics.
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.controller,
    required this.updates,
    required this.strings,
    required this.locale,
  });

  final VpnController controller;
  final UpdateController updates;
  final AppStrings strings;
  final LocaleController locale;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        _Group(
          title: strings.connectionSection,
          children: [
            _CoreTile(controller: controller, strings: strings),
            Material(color: Colors.transparent, child: CoreOptions(controller, strings)),
            const Divider(),
            _SwitchTile(
              icon: Icons.power_settings_new_rounded,
              title: strings.autoConnect,
              subtitle: strings.autoConnectHint,
              value: controller.autoConnect,
              onChanged: controller.setAutoConnect,
            ),
            _SwitchTile(
              icon: Icons.autorenew_rounded,
              title: strings.autoReconnect,
              subtitle: strings.autoReconnectHint,
              value: controller.autoReconnect,
              onChanged: controller.setAutoReconnect,
            ),
            _InfoTile(
              icon: _networkIcon(controller.networkType),
              title: strings.networkLabel,
              value: strings.networkName(controller.networkType),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.checkTitle,
          children: [_CheckTile(controller: controller, strings: strings)],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.smartTitle,
          children: [
            _SwitchTile(
              icon: Icons.auto_awesome_rounded,
              title: strings.autoSwitch,
              subtitle: strings.autoSwitchHint,
              value: controller.autoSwitch,
              onChanged: controller.setAutoSwitch,
            ),
            _ActionTile(
              icon: Icons.health_and_safety_outlined,
              title: strings.resetHealth,
              subtitle: strings.resetHealthHint,
              onTap: () async {
                await controller.resetServerHealth();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(strings.healthReset)));
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.eventsTitle,
          children: [
            if (controller.events.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Text(
                  strings.eventsEmpty,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.muted,
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  children: [
                    for (final event in controller.events.take(10))
                      _EventRow(
                        event: event,
                        controller: controller,
                        strings: strings,
                      ),
                  ],
                ),
              ),
            _ActionTile(
              icon: Icons.copy_rounded,
              title: strings.copyDiagnostics,
              subtitle: strings.diagnosticsFormat,
              onTap: () async {
                await Clipboard.setData(
                  ClipboardData(text: controller.diagnosticsText),
                );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(strings.diagnosticsCopied)),
                );
              },
            ),
            _ActionTile(
              icon: Icons.clear_all_rounded,
              title: strings.clearEvents,
              subtitle: strings.eventsTitle,
              onTap: controller.clearEvents,
            ),
          ],
        ),
        if (controller.isWindows && controller.windowsTunnelMode != null) ...[
          const SizedBox(height: 14),
          _Group(
            title: strings.windowsSection,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.tunnelMode,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ProxyMode>(
                        segments: [
                          ButtonSegment(
                            value: ProxyMode.tun,
                            label: Text(
                              strings.tunnelModeTun,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                          ButtonSegment(
                            value: ProxyMode.systemProxy,
                            label: Text(
                              strings.tunnelModeSystem,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                        selected: {controller.windowsTunnelMode!},
                        onSelectionChanged: (selection) =>
                            controller.setWindowsTunnelMode(selection.first),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      strings.tunnelModeHint,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        _Group(
          title: strings.languageLabel,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: _LanguageChoice(
                      label: strings.persian,
                      active: locale.language == AppLanguage.fa,
                      onTap: () => locale.setLanguage(AppLanguage.fa),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LanguageChoice(
                      label: strings.english,
                      active: locale.language == AppLanguage.en,
                      onTap: () => locale.setLanguage(AppLanguage.en),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.refreshSection,
          children: [
            _InfoTile(
              icon: Icons.update_rounded,
              title: strings.lastUpdate,
              value: strings.ago(controller.updatedAt),
              trailing: controller.fetching
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : IconButton(
                      onPressed: controller.refresh,
                      tooltip: strings.refreshServers,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                strings.updateNote,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.faint,
                  height: 1.6,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.updatesTitle,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: UpdateCard(updates: updates, strings: strings),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.dataSection,
          children: [
            _ActionTile(
              icon: Icons.delete_outline_rounded,
              title: strings.clearStatistics,
              subtitle: strings.clearStatisticsHint,
              danger: true,
              onTap: () => _confirmClear(context),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.aboutSection,
          children: [
            _InfoTile(
              icon: Icons.apps_rounded,
              title: strings.version,
              value: AppStrings.appVersion,
            ),
            _InfoTile(
              icon: Icons.memory_rounded,
              title: strings.engineVersion,
              value: controller.engineVersion ?? strings.unknown,
            ),
            _InfoTile(
              icon: Icons.cloud_download_outlined,
              title: strings.profileSource,
              value: strings.profileSourceValue,
            ),
            if (Platform.isWindows && controller.serviceNeedsInstall)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  strings.serviceInstallHint,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.muted,
                    height: 1.6,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _Group(
          title: strings.privacyTitle,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
              child: Text(
                strings.privacyBody,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.75,
                  color: AppColors.muted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          '${strings.appName} · ${strings.versionLabel}',
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 10.5, color: AppColors.faint),
        ),
        const SizedBox(height: 4),
        Text(
          strings.madeFor,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 10.5, color: AppColors.faint),
        ),
      ],
    );
  }

  static IconData _networkIcon(String type) => switch (type) {
    'wifi' => Icons.wifi_rounded,
    'mobile' => Icons.signal_cellular_alt_rounded,
    'ethernet' => Icons.settings_ethernet_rounded,
    'none' => Icons.wifi_off_rounded,
    _ => Icons.lan_rounded,
  };

  Future<void> _confirmClear(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          strings.clearStatistics,
          style: const TextStyle(fontSize: 17),
        ),
        content: Text(
          strings.clearStatisticsHint,
          style: const TextStyle(fontSize: 13, color: AppColors.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.confirm),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await controller.clearStatistics();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(strings.statisticsCleared)));
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.muted,
              letterSpacing: 0.2,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Row(
        children: [
          _IconBox(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppColors.muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
            activeTrackColor: AppColors.mint,
          ),
        ],
      ),
    );
  }
}

/// Core selector.
///
/// Tor, Psiphon and a custom SOCKS proxy route through a proxy already running
/// on the device. Their address can be configured before the proxy starts.
class _CoreTile extends StatefulWidget {
  const _CoreTile({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  State<_CoreTile> createState() => _CoreTileState();
}

class _CoreTileState extends State<_CoreTile> {
  late final TextEditingController _host = TextEditingController(
    text: widget.controller.proxyHost,
  );
  late final TextEditingController _port = TextEditingController(
    text: '${widget.controller.proxyPort}',
  );

  Future<void> _configure() async {
    final s = widget.strings;
    var input = '';
    var saving = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          Future<void> save(String? value) async {
            if (saving) return;
            update(() => saving = true);
            try {
              await widget.controller.configurePsiphon(value);
              if (dialog.mounted) Navigator.pop(dialog);
            } catch (_) {
              if (!dialog.mounted) return;
              update(() {
                saving = false;
                error = s.pick('تنظیمات ذخیره نشد. محتوای JSON و وضعیت اتصال را بررسی کنید.',
                    'Could not save. Check the JSON and disconnect first.');
              });
            }
          }
          return AlertDialog(
            title: Text(s.corePsiphon),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(s.pick(
                  'سایفون با تنظیمات پیش‌فرض آماده است. در صورت نیاز، فایل JSON توزیع‌کنندهٔ مورد اعتماد را جایگزین کنید.',
                  'Psiphon is preconfigured. Optionally paste a trusted distribution JSON to override the defaults.',
                )),
                if (Platform.isWindows)
                  Text(s.pick('نسخهٔ کلاینت ویندوز (ClientVersion) باید بالاتر از ۴۴ باشد.',
                      'The distribution must specify a Windows ClientVersion above 44.')),
                const SizedBox(height: 12),
                TextField(
                  minLines: 3, maxLines: 7, textDirection: TextDirection.ltr,
                  enableSuggestions: false, autocorrect: false,
                  decoration: InputDecoration(labelText: 'JSON', errorText: error, errorMaxLines: 4),
                  onChanged: (value) => input = value,
                ),
              ]),
            ),
            actions: [
              if (widget.controller.psiphonAvailable)
                TextButton(onPressed: saving ? null : () => save(null),
                  child: Text(s.pick('بازگشت به پیش‌فرض', 'Restore defaults'))),
              TextButton(onPressed: saving ? null : () => Navigator.pop(dialog), child: Text(s.cancel)),
              FilledButton(onPressed: saving ? null : () => save(input),
                child: Text(s.pick('ذخیره', 'Save'))),
            ],
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final strings = widget.strings;
    final core = controller.core;
    final available = switch (core) {
      CoreKind.xray => controller.xrayAvailable,
      CoreKind.aether => controller.aetherAvailable,
      // A bundled Android Tor/Psiphon is started on demand, so it is not
      // "unavailable" just because no local port is up yet.
      CoreKind.tor => controller.bundledTor || controller.localProxyAvailable,
      CoreKind.psiphon =>
        controller.psiphonAvailable || controller.localProxyAvailable,
      CoreKind.customProxy => controller.localProxyAvailable,
      _ => true,
    };
    final subtitle = switch (core) {
      CoreKind.chain => strings.pick('زنجیره به‌صورت خودکار ذخیره می‌شود.', 'Chain changes are saved automatically.'),
      CoreKind.aether => controller.aetherAvailable
          ? strings.coreAetherReady
          : strings.coreAetherMissing,
      CoreKind.xray when Platform.isAndroid => controller.xrayAvailable
          ? strings.coreAndroidXray
          : strings.coreAndroidUnsupported,
      CoreKind.xray => controller.xrayAvailable
          ? strings.coreXrayReady
          : strings.coreXrayMissing,
      CoreKind.tor when controller.bundledTor => strings.coreAndroidTor,
      CoreKind.tor => available ? strings.coreTorReady : strings.coreTorMissing,
      CoreKind.psiphon when controller.psiphonAvailable => strings.coreAndroidPsiphon,
      CoreKind.psiphon when Platform.isAndroid => controller.psiphonSupported
          ? strings.coreAndroidPsiphonMissing
          : strings.pick('این نسخهٔ سایفون روی دستگاه شما پشتیبانی نمی‌شود.',
              'This Psiphon build is unsupported on your device.'),
      CoreKind.psiphon => available ? strings.corePsiphonReady : strings.corePsiphonMissing,
      CoreKind.customProxy => strings.coreCustomHint,
      _ => strings.coreSingboxHint,
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconBox(icon: Icons.memory_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  strings.coreLabel,
                  style: const TextStyle(fontSize: 13, color: AppColors.ink),
                ),
              ),
              IconButton(
                onPressed: () async {
                  await controller.refreshXrayAvailability();
                  await controller.refreshAetherAvailability();
                  await controller.refreshProxyAvailability();
                },
                tooltip: strings.coreRefresh,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                icon: const Icon(Icons.refresh_rounded, size: 17),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: DropdownButton<CoreKind>(
              value: core,
              isExpanded: true,
              isDense: false,
              borderRadius: BorderRadius.circular(16),
              items: [
                DropdownMenuItem(
                  value: CoreKind.singbox,
                  child: Text(strings.coreSingbox),
                ),
                DropdownMenuItem(
                  value: CoreKind.xray,
                  child: Text(strings.coreXray),
                ),
                DropdownMenuItem(
                  value: CoreKind.aether,
                  child: Text(strings.coreAether),
                ),
                DropdownMenuItem(
                  value: CoreKind.tor,
                  child: Text(strings.coreTor),
                ),
                DropdownMenuItem(
                  value: CoreKind.psiphon,
                  child: Text(strings.corePsiphon),
                ),
                DropdownMenuItem(
                  value: CoreKind.chain,
                  child: Text(strings.chainTitle),
                ),
                DropdownMenuItem(
                  value: CoreKind.customProxy,
                  child: Text(strings.coreCustom),
                ),
              ],
              onChanged: controller.busy || controller.isTransitioning
                  ? null
                  : (value) async {
                      if (value == null) return;
                      await controller.setCore(value);
                      if (!mounted) return;
                      _host.text = controller.proxyHost;
                      _port.text = '${controller.proxyPort}';
                    },
            ),
          ),
          if (controller.isChain)
            ChainPanel(controller: controller, strings: strings),
          if (controller.usesPsiphon && controller.psiphonSupported)
            TextButton.icon(
              onPressed: controller.busy || controller.isConnected || controller.isTransitioning
                  ? null : _configure,
              icon: const Icon(Icons.data_object_rounded),
              label: Text(strings.pick('تنظیمات سایفون', 'Configure Psiphon')),
            ),
          if (controller.usesAether)
            TextButton.icon(
              onPressed: controller.canEditChain
                  ? () => editCore(context, controller, strings, 'aether')
                  : null,
              icon: const Icon(Icons.public_rounded),
              label: Text(strings.aetherSettings),
            ),
          if (controller.isLocalProxyCore && !controller.isChain && !controller.usesBundledProxy) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _host,
                    decoration: InputDecoration(
                      labelText: strings.coreHost,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: strings.corePort,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => controller.setProxyAddress(
                    _host.text,
                    int.tryParse(_port.text) ?? 0,
                  ),
                  tooltip: strings.coreApply,
                  icon: const Icon(Icons.check_rounded, size: 18),
                ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 10.5,
              // A missing backend is a warning, not neutral text: the user has
              // to see why a connect attempt would fail.
              color: available ? AppColors.muted : AppColors.danger,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {  const _InfoTile({
    required this.icon,
    required this.title,
    required this.value,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          _IconBox(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 13, color: AppColors.ink),
            ),
          ),
          if (trailing != null)
            trailing!
          else
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            _IconBox(icon: icon, danger: danger),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: danger ? AppColors.danger : AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: AppColors.faint,
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckTile extends StatelessWidget {
  const _CheckTile({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final String status;
    final Color color;
    if (controller.verifying) {
      status = strings.checking;
      color = AppColors.muted;
    } else if (controller.verifyError != null) {
      status = '${strings.checkFailed}: ${controller.verifyError}';
      color = AppColors.danger;
    } else if (controller.lastVerifiedAt != null) {
      status =
          '${strings.checkOk} · ${controller.lastVerifyMs} ms · '
          '${strings.ago(controller.lastVerifiedAt)}';
      color = AppColors.mintDeep;
    } else {
      status = strings.notChecked;
      color = AppColors.muted;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconBox(icon: Icons.verified_user_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.checkTitle,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.checkBody,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: AppColors.muted,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  status,
                  style: TextStyle(fontSize: 11, color: color, height: 1.4),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: controller.verifying
                    ? null
                    : controller.checkConnection,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.softMint,
                  foregroundColor: AppColors.mintDeep,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text(strings.checkNow),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.speed_rounded, size: 15, color: AppColors.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  controller.probingDelays
                      ? strings.latencyMeasuring
                      : strings.retestLatency,
                  style: const TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
              IconButton(
                onPressed: controller.probingDelays
                    ? null
                    : controller.refreshLatency,
                tooltip: strings.retestLatency,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(
                Icons.speed_rounded,
                size: 15,
                color: AppColors.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.measuringAll
                          ? strings.measuringServers(
                              controller.measuredServers,
                              controller.measureTotal,
                            )
                          : strings.measureAllServers,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                    if (controller.measuringAll) ...[
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: controller.measureTotal == 0
                              ? null
                              : controller.measuredServers /
                                    controller.measureTotal,
                          minHeight: 4,
                          backgroundColor: AppColors.section,
                          color: AppColors.mintDeep,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed:
                    controller.measuringAll ||
                        !controller.isConnected ||
                        !controller.hasServers
                    ? null
                    : controller.measureAllServers,
                tooltip: strings.measureAllServers,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            strings.measureAllHint,
            style: const TextStyle(fontSize: 9.5, color: AppColors.faint),
          ),
        ],
      ),
    );
  }
}

class _LanguageChoice extends StatelessWidget {
  const _LanguageChoice({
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
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? AppColors.softMint : AppColors.section,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? AppColors.mint.withValues(alpha: 0.5)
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

class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.event,
    required this.controller,
    required this.strings,
  });

  final ConnectionEvent event;
  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final server = event.serverTag == null
        ? null
        : controller.catalog.byTag(event.serverTag!);
    final parts = <String>[_eventLabel(strings, event.kind)];
    if (server != null) {
      parts.add('${server.flag} ${strings.server(server.number)}');
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            strings.clock(event.at),
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 10, color: AppColors.faint),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

String _eventLabel(AppStrings strings, ConnectionEventKind kind) =>
    switch (kind) {
      ConnectionEventKind.connect => strings.eventConnect,
      ConnectionEventKind.disconnect => strings.eventDisconnect,
      ConnectionEventKind.switchServer => strings.eventSwitch,
      ConnectionEventKind.failure => strings.eventFailure,
      ConnectionEventKind.healthDrop => strings.eventHealthDrop,
      ConnectionEventKind.autoSwitch => strings.eventAutoSwitch,
      ConnectionEventKind.watchdog => strings.eventWatchdog,
    };

class _IconBox extends StatelessWidget {
  const _IconBox({required this.icon, this.danger = false});
  final IconData icon;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: danger ? AppColors.dangerSoft : AppColors.section,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        icon,
        size: 17,
        color: danger ? AppColors.danger : AppColors.muted,
      ),
    );
  }
}
