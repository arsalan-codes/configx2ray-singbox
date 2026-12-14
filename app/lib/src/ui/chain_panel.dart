import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../proxy_chain.dart';
import '../theme.dart';
import '../vpn_controller.dart';

/// Both Settings and Locations edit the same saved route.
class ChainPanel extends StatelessWidget {
  const ChainPanel({super.key, required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  Future<void> _add(BuildContext context) async {
    final current = controller.chain;
    final options = controller.chainCatalog.nodes.values
        .where((node) => !current.ids.contains(node.id))
        .toList()
      ..sort((a, b) {
        final sa = controller.scoreOf(a.server) ?? double.infinity;
        final sb = controller.scoreOf(b.server) ?? double.infinity;
        return sa == sb ? a.server.feedRank.compareTo(b.server.feedRank) : sa.compareTo(sb);
      });
    var query = '';
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final visible = options.where((n) {
            final name = countryName(n.server.countryCode, strings.language);
            return '$name ${n.server.tag} ${n.protocol}'.toLowerCase().contains(query);
          }).toList();
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
            child: FractionallySizedBox(
              heightFactor: .84,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    onChanged: (v) => update(() => query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      hintText: strings.searchServers,
                      prefixIcon: const Icon(Icons.search_rounded),
                    ),
                  ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(child: Text(strings.noServersFound))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (_, index) {
                            final node = visible[index];
                            final server = node.server;
                            return ListTile(
                              leading: Text(server.flag, style: const TextStyle(fontSize: 24)),
                              title: Text(server.tag, textDirection: TextDirection.ltr),
                              subtitle: Text('${countryName(server.countryCode, strings.language)} · ${node.protocol}'),
                              trailing: const Icon(Icons.add_circle_outline_rounded),
                              onTap: () => Navigator.pop(context, node.id),
                            );
                          },
                        ),
                ),
              ]),
            ),
          );
        },
      ),
    );
    if (!context.mounted || id == null || !identical(current, controller.chain) ||
        !controller.chainCatalog.nodes.containsKey(id)) return;
    await controller.saveChain(ProxyChain(entry: current.entry, ids: [...current.ids, id]));
  }

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final c = controller;
    final plan = c.chain;
    final editable = c.canEditChain;
    final nodes = c.chainCatalog.nodes;
    final missing = plan.ids.any((id) => !nodes.containsKey(id));
    final offset = plan.entry.gatewayHops + 1;
    final needsPsiphon = plan.entry.usesPsiphon && !c.psiphonAvailable;
    final needsAether = plan.entry.usesAether && !c.aetherAvailable;
    final more = nodes.keys.any((id) => !plan.ids.contains(id));
    void change(int index, {bool remove = false}) {
      final ids = plan.ids.toList();
      final value = ids.removeAt(index);
      if (!remove) ids.insert(index - 1, value);
      c.saveChain(ProxyChain(entry: plan.entry, ids: ids));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.link_rounded, color: AppColors.mintDeep),
          const SizedBox(width: 8),
          Expanded(child: Text(s.chainTitle, style: Theme.of(context).textTheme.titleMedium)),
          IconButton(
            tooltip: s.refreshServers,
            onPressed: editable ? c.refresh : null,
            icon: const Icon(Icons.sync_rounded),
          ),
        ]),
        Text(s.pick('مسیر از بالا به پایین است. آخرین سرور، خروجی اینترنت است. فقط کانفیگ‌های TCP سازگار نمایش داده می‌شوند.',
            'Traffic follows the list from top to bottom. The last server is the exit. Only compatible TCP profiles are shown.'),
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        DropdownButtonFormField<ChainEntry>(
          initialValue: plan.entry,
          key: ValueKey(plan.entry),
          isExpanded: true,
          decoration: InputDecoration(labelText: s.pick('ورودی مسیر', 'First hop')),
          items: [
            DropdownMenuItem(value: ChainEntry.servers, child: Text(s.pick('فقط سرورها', 'Servers only'))),
            DropdownMenuItem(value: ChainEntry.tor, child: Text(s.coreTor)),
            DropdownMenuItem(value: ChainEntry.psiphon, child: Text(s.corePsiphon)),
            DropdownMenuItem(value: ChainEntry.aether, child: Text(s.coreAether)),
            DropdownMenuItem(
              value: ChainEntry.aetherPsiphon,
              child: Text(s.chainAetherPsiphon),
            ),
          ],
          onChanged: !editable ? null : (entry) {
            if (entry != null) c.saveChain(ProxyChain(entry: entry, ids: plan.ids));
          },
        ),
        if (plan.entry == ChainEntry.aetherPsiphon) ...[
          const SizedBox(height: 6),
          Text(
            s.pick(
              'سایفون از داخل تونل Aether به بروکرهایش وصل می‌شود؛ سرور خروجی همان سرورهای فهرست زیر است.',
              'Psiphon reaches its brokers through the Aether tunnel; the exit is still the last server below.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (c.fetching) const LinearProgressIndicator(),
        if (plan.entry == ChainEntry.tor && c.isWindows && !c.bundledTor)
          Text(s.pick('ابتدا پروکسی محلی Tor را در ویندوز اجرا کنید.',
              'Start your local Tor SOCKS proxy on Windows first.')),
        if (needsAether)
          Text(
            s.coreAetherMissing,
            style: const TextStyle(color: AppColors.danger),
          ),
        if (needsPsiphon)
          Text(c.psiphonSupported
              ? s.pick('در تنظیمات، پیکربندی سایفون را وارد کنید.', 'Import the Psiphon configuration in Settings.')
              : s.pick('سایفون داخلی روی این دستگاه پشتیبانی نمی‌شود.', 'Bundled Psiphon is unavailable on this device.'),
              style: const TextStyle(color: AppColors.danger)),
        if (plan.entry.usesAether)
          _Hop(
            number: 1,
            title: s.coreAether,
            detail: s.pick('ورودی WARP', 'WARP entry'),
          ),
        if (plan.entry.usesPsiphon)
          _Hop(
            number: plan.entry.usesAether ? 2 : 1,
            title: s.corePsiphon,
            detail: plan.entry.usesAether
                ? s.pick('روی Aether', 'over Aether')
                : s.pick('ورودی', 'Entry'),
          ),
        if (plan.entry.usesTor)
          _Hop(
            number: 1,
            title: s.coreTor,
            detail: s.pick('ورودی', 'Entry'),
          ),
        for (var i = 0; i < plan.ids.length; i++)
          _Hop(
            number: i + offset,
            title: nodes[plan.ids[i]]?.server.tag ?? s.pick('سرور حذف شده', 'Missing server'),
            missing: nodes[plan.ids[i]] == null,
            detail: [
              if (nodes[plan.ids[i]] case final node?) node.protocol,
              if (i == plan.ids.length - 1) s.pick('خروجی', 'Exit'),
            ].join(' · '),
            controls: [
              if (i > 0)
                IconButton(
                  tooltip: s.pick('انتقال به بالا', 'Move up'),
                  onPressed: editable ? () => change(i) : null,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 19),
                ),
              IconButton(
                tooltip: s.pick('حذف مرحله', 'Remove hop'),
                onPressed: editable ? () => change(i, remove: true) : null,
                icon: const Icon(Icons.close_rounded, size: 19),
              ),
            ],
          ),
        if (editable)
          OutlinedButton.icon(
            onPressed: more ? () => _add(context) : null,
            icon: const Icon(Icons.add_rounded),
            label: Text(s.pick('افزودن سرور', 'Add server')),
          ),
        if (c.isConnected)
          Text(s.pick('برای تغییر مسیر، ابتدا اتصال را قطع کنید.', 'Disconnect to edit the route.')),
        if (missing)
          Text(s.pick('قبل از اتصال بعدی، سرور حذف‌شده را جایگزین کنید.',
              'Replace the missing server before reconnecting.'),
              style: const TextStyle(color: AppColors.danger))
        else if (plan.ids.length < plan.minimumServers)
          Text(plan.entry == ChainEntry.servers
              ? s.pick('حداقل دو سرور متفاوت انتخاب کنید.', 'Select two or more different servers.')
              : s.pick('حداقل یک سرور خروجی انتخاب کنید.', 'Select at least one exit server.')),
        if (c.isConnected || c.chainReady)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: AppColors.softMint, borderRadius: BorderRadius.circular(12)),
            child: Text(c.chainPath, textDirection: TextDirection.ltr,
                textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }
}

class _Hop extends StatelessWidget {
  const _Hop({required this.number, required this.title, required this.detail,
      this.controls = const [], this.missing = false});
  final int number;
  final String title;
  final String detail;
  final List<Widget> controls;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    final color = missing ? AppColors.danger : AppColors.mintDeep;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        CircleAvatar(radius: 15, backgroundColor: color.withValues(alpha: .1),
            child: Text('$number', style: TextStyle(color: color, fontSize: 13))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          if (detail.isNotEmpty) Text(detail, style: Theme.of(context).textTheme.bodySmall),
        ])),
        ...controls,
      ]),
    );
  }
}
