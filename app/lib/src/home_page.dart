import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:provider/provider.dart';

import 'settings_sheet.dart';
import 'vpn_controller.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VpnController>();
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('arsalanConfs', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(
              'sing-box VPN',
              style: TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'به‌روزرسانی اشتراک',
            onPressed: controller.fetching ? null : () => controller.refresh(),
            icon: controller.fetching
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'تنظیمات',
            onPressed: () => showSettingsSheet(context, controller),
            icon: const Icon(Icons.tune_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: controller.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _ConnectCard(controller: controller),
            if (controller.error != null)
              _ErrorBanner(
                message: controller.error!,
                onDismiss: controller.clearError,
              ),
            const SizedBox(height: 16),
            _ProfileCard(controller: controller),
            if (controller.isConnected && controller.groups.isNotEmpty) ...[
              const SizedBox(height: 16),
              _GroupsCard(controller: controller),
            ],
            const SizedBox(height: 16),
            _LogsCard(controller: controller),
            const SizedBox(height: 12),
            Text(
              Platform.isWindows
                  ? 'ویندوز: اتصال از طریق سرویس سیستمی و کارت شبکه مجازی (TUN).'
                  : 'اندروید: اتصال از طریق VpnService و مجوز سیستمی VPN.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectCard extends StatelessWidget {
  const _ConnectCard({required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final connected = controller.isConnected;
    final accent = connected ? scheme.primary : Colors.white70;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: connected ? scheme.primary.withValues(alpha: 0.45) : Colors.white12,
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: connected
              ? const [Color(0xFF0E3A2A), Color(0xFF0D1613)]
              : const [Color(0xFF181E26), Color(0xFF0E1217)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.12),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(
                  connected
                      ? Icons.shield_rounded
                      : Icons.power_settings_new_rounded,
                  color: accent,
                  size: 28,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.statusLabel,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      connected
                          ? 'ترافیک از نود ${controller.selectedNode} عبور می‌کند'
                          : 'برای برقراری تونل، دکمه اتصال را بزنید',
                      style: const TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (connected) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                _RateTile(
                  icon: Icons.south_rounded,
                  label: 'دانلود',
                  value: _formatRate(controller.traffic?.downlink ?? 0),
                ),
                const SizedBox(width: 12),
                _RateTile(
                  icon: Icons.north_rounded,
                  label: 'آپلود',
                  value: _formatRate(controller.traffic?.uplink ?? 0),
                ),
              ],
            ),
          ],
          if (controller.serviceNeedsInstall) ...[
            const SizedBox(height: 14),
            const Text(
              'اولین اتصال، سرویس ویندوز را نصب می‌کند و تأیید مدیر (UAC) می‌خواهد.',
              style: TextStyle(fontSize: 11, color: Colors.amberAccent),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              onPressed: controller.canConnect
                  ? (connected ? controller.disconnect : controller.connect)
                  : null,
              style: FilledButton.styleFrom(
                backgroundColor: connected ? Colors.white12 : scheme.primary,
                foregroundColor: connected ? Colors.white : Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: controller.busy || controller.isTransitioning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(connected ? Icons.stop_rounded : Icons.bolt_rounded),
              label: Text(
                connected ? 'قطع اتصال' : 'اتصال',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RateTile extends StatelessWidget {
  const _RateTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: Colors.white54),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style:
                          const TextStyle(fontSize: 10, color: Colors.white54)),
                  Text(value,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF3A1216),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Colors.redAccent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: const Color(0xFF12171D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Colors.white10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.playlist_play_rounded,
                    size: 18, color: Colors.white54),
                const SizedBox(width: 8),
                const Text('پروفایل فعال',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const Spacer(),
                TextButton(
                  onPressed: controller.fetching ? null : () => controller.refresh(),
                  child: const Text('به‌روزرسانی'),
                ),
              ],
            ),
            _InfoRow(
              label: 'منبع',
              value: controller.manualPath != null
                  ? '${controller.sourceLabel} (فایل دستی)'
                  : controller.sourceLabel,
            ),
            _InfoRow(label: 'نام پروفایل', value: controller.profileName),
            _InfoRow(
              label: 'تعداد گره',
              value: controller.nodeCount > 0
                  ? '${controller.nodeCount}'
                  : 'نامشخص',
            ),
            _InfoRow(
              label: 'آخرین دریافت',
              value: _relativeTime(controller.updatedAt),
            ),
            if (Platform.isWindows)
              _InfoRow(
                label: 'سرویس ویندوز',
                value: _serviceLabel(controller.serviceStatus),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(label,
              style: const TextStyle(fontSize: 12, color: Colors.white38)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.left,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupsCard extends StatelessWidget {
  const _GroupsCard({required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    final group = controller.activeGroup;
    return Card(
      elevation: 0,
      color: const Color(0xFF12171D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Colors.white10),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.hub_rounded, size: 18, color: Colors.white54),
                SizedBox(width: 8),
                Text('گروه‌ها و نودها',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in controller.groups)
                  ChoiceChip(
                    label: Text(
                      item.tag,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: controller.activeGroupTag == item.tag,
                    onSelected: (_) => controller.setActiveGroup(item.tag),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (group == null || group.items == null || group.items!.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('لیست نودها هنوز از هسته دریافت نشده است.',
                    style: TextStyle(fontSize: 12, color: Colors.white38)),
              )
            else
              _NodeList(
                group: group,
                onSelect: (tag) => controller.selectNode(group.tag, tag),
              ),
          ],
        ),
      ),
    );
  }
}

class _NodeList extends StatefulWidget {
  const _NodeList({required this.group, required this.onSelect});

  final ClientGroup group;
  final ValueChanged<String> onSelect;

  @override
  State<_NodeList> createState() => _NodeListState();
}

class _NodeListState extends State<_NodeList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final items = widget.group.items!
        .where((item) =>
            _query.isEmpty ||
            item.tag.toLowerCase().contains(_query.toLowerCase()))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          onChanged: (value) => setState(() => _query = value.trim()),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'جستجوی نود (${widget.group.items!.length})',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            filled: true,
            fillColor: Colors.black.withValues(alpha: 0.25),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
          style: const TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final selected = widget.group.selected == item.tag;
              return ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                selected: selected,
                selectedTileColor: const Color(0xFF12351F),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(
                  item.tag,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
                trailing: item.urlTestDelay > 0
                    ? Text(
                        '${item.urlTestDelay} ms',
                        style: TextStyle(
                          fontSize: 11,
                          color: _delayColor(item.urlTestDelay),
                        ),
                      )
                    : null,
                onTap: () => widget.onSelect(item.tag),
              );
            },
          ),
        ),
      ],
    );
  }

  static Color _delayColor(int delay) {
    if (delay < 250) return const Color(0xFF34D399);
    if (delay < 600) return const Color(0xFFFBBF24);
    return const Color(0xFFF87171);
  }
}

class _LogsCard extends StatelessWidget {
  const _LogsCard({required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.logs.isEmpty) return const SizedBox.shrink();
    return Card(
      elevation: 0,
      color: const Color(0xFF12171D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Colors.white10),
      ),
      child: ExpansionTile(
        shape: const Border(),
        leading: const Icon(Icons.terminal_rounded,
            size: 18, color: Colors.white54),
        title: const Text('گزارش هسته', style: TextStyle(fontSize: 13)),
        subtitle: Text(
          '${controller.logs.length} خط آخر',
          style: const TextStyle(fontSize: 11, color: Colors.white38),
        ),
        children: [
          SizedBox(
            height: 220,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              itemCount: controller.logs.length,
              itemBuilder: (context, index) {
                final log = controller.logs[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    log.message,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.4,
                      fontFamily: 'monospace',
                      color: log.level <= 2
                          ? const Color(0xFFF87171)
                          : log.level == 3
                              ? const Color(0xFFFBBF24)
                              : Colors.white54,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _formatRate(int bytesPerSecond) {
  if (bytesPerSecond <= 0) return '—';
  const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
  var value = bytesPerSecond.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

String _relativeTime(DateTime? time) {
  if (time == null) return 'هرگز';
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return 'همین حالا';
  if (diff.inHours < 1) return '${diff.inMinutes} دقیقه پیش';
  if (diff.inDays < 1) return '${diff.inHours} ساعت پیش';
  return '${diff.inDays} روز پیش';
}

String _serviceLabel(WindowsServiceStatus? status) {
  return switch (status) {
    WindowsServiceStatus.running => 'در حال اجرا',
    WindowsServiceStatus.stopped => 'نصب‌شده، متوقف',
    WindowsServiceStatus.notInstalled => 'نصب‌نشده',
    WindowsServiceStatus.unknown => 'نامشخص',
    WindowsServiceStatus.error => 'خطا در دسترسی',
    WindowsServiceStatus.unsupported => 'پشتیبانی نمی‌شود',
    null => 'بررسی‌نشده',
  };
}
