import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'subscription_repository.dart';
import 'vpn_controller.dart';

Future<void> showSettingsSheet(
  BuildContext context,
  VpnController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: const Color(0xFF0E1217),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => SettingsSheet(controller: controller),
  );
}

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.controller});

  final VpnController controller;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late final TextEditingController _url =
      TextEditingController(text: widget.controller.subscriptionUrl);
  bool _picking = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _saveUrl() async {
    FocusScope.of(context).unfocus();
    await widget.controller.saveSubscriptionUrl(_url.text);
    if (!mounted) return;
    if (widget.controller.error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اشتراک ذخیره و دریافت شد.')),
      );
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickFile() async {
    setState(() => _picking = true);
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'انتخاب پروفایل sing-box',
        type: FileType.custom,
        allowedExtensions: const ['json', 'txt', 'yaml', 'yml'],
      );
      if (picked == null) return;
      var path = picked.path;
      if (path == null) {
        final dir = await getTemporaryDirectory();
        final target = File(p.join(dir.path, picked.name));
        await target.writeAsBytes(await picked.xFile.readAsBytes(), flush: true);
        path = target.path;
      }
      await widget.controller.importFile(path);
      if (!mounted) return;
      if (widget.controller.error == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('پروفایل «${picked.name}» بارگذاری شد.')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final controller = widget.controller;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'تنظیمات',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                const _SectionTitle('منبع اشتراک'),
                const SizedBox(height: 8),
                TextField(
                  controller: _url,
                  enabled: !controller.fetching,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: defaultSubscriptionUrl,
                    filled: true,
                    fillColor: Colors.black.withValues(alpha: 0.25),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            controller.fetching ? null : _saveUrl,
                        icon: controller.fetching
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.cloud_download_rounded, size: 18),
                        label: const Text('ذخیره و دریافت'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: () {
                        _url.text = defaultSubscriptionUrl;
                      },
                      child: const Text('پیش‌فرض'),
                    ),
                  ],
                ),
                if (controller.manualPath != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF14251C),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.description_rounded, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('فایل دستی فعال است',
                                  style: TextStyle(fontSize: 12)),
                              Text(
                                p.basename(controller.manualPath!),
                                textDirection: TextDirection.ltr,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.white54),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: controller.fetching
                              ? null
                              : controller.clearManualFile,
                          child: const Text('حذف'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _picking || controller.fetching ? null : _pickFile,
                  icon: _picking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('بارگذاری از فایل (JSON / YAML / TXT)'),
                ),
                if (controller.error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    controller.error!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFF87171),
                      height: 1.5,
                    ),
                  ),
                ],
                const Divider(height: 32),
                if (Platform.isWindows) ...[
                  const _SectionTitle('حالت پروکسی (ویندوز)'),
                  const SizedBox(height: 10),
                  SegmentedButton<ProxyMode>(
                    segments: const [
                      ButtonSegment(
                        value: ProxyMode.tun,
                        label: Text('TUN'),
                        icon: Icon(Icons.vpn_lock_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: ProxyMode.systemProxy,
                        label: Text('پروکسی سیستم'),
                        icon: Icon(Icons.settings_ethernet_rounded, size: 16),
                      ),
                    ],
                    selected: {controller.proxyMode},
                    onSelectionChanged: (value) =>
                        controller.setProxyMode(value.first),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    controller.proxyMode == ProxyMode.tun
                        ? 'تمام ترافیک سیستم از کارت شبکه مجازی عبور می‌کند.'
                        : 'فقط برنامه‌هایی که تنظیمات پروکسی ویندوز را دنبال می‌کنند عبور می‌کنند.',
                    style:
                        const TextStyle(fontSize: 11, color: Colors.white38),
                  ),
                  const SizedBox(height: 14),
                  _ServiceStatusRow(status: controller.serviceStatus),
                  const Divider(height: 32),
                ],
                const _SectionTitle('درباره'),
                const SizedBox(height: 8),
                const Text(
                  'arsalanConfs VPN\n'
                  'موتور: sing-box 1.14.4\n'
                  'اتصال: VpnService در اندروید، سرویس سیستمی در ویندوز\n'
                  'پروفایل به‌صورت خودکار از اشتراک دریافت و ذخیره می‌شود.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white54,
                    height: 1.7,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    );
  }
}

class _ServiceStatusRow extends StatelessWidget {
  const _ServiceStatusRow({required this.status});

  final WindowsServiceStatus? status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      WindowsServiceStatus.running => ('در حال اجرا', const Color(0xFF34D399)),
      WindowsServiceStatus.stopped => ('نصب‌شده، متوقف', const Color(0xFFFBBF24)),
      WindowsServiceStatus.notInstalled => ('نصب‌نشده', Colors.white54),
      WindowsServiceStatus.unknown => ('نامشخص', Colors.white54),
      WindowsServiceStatus.error => ('خطا در دسترسی', const Color(0xFFF87171)),
      WindowsServiceStatus.unsupported => ('پشتیبانی نمی‌شود', Colors.white54),
      null => ('بررسی‌نشده', Colors.white54),
    };
    return Row(
      children: [
        const Icon(Icons.dns_rounded, size: 18, color: Colors.white54),
        const SizedBox(width: 8),
        const Text('سرویس ویندوز', style: TextStyle(fontSize: 12)),
        const Spacer(),
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label,
            style: TextStyle(fontSize: 11, color: color)),
      ],
    );
  }
}
