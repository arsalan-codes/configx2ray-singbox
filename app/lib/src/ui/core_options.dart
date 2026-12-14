import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/app_strings.dart';
import '../subscription_repository.dart';
import '../transports.dart';
import 'psiphon_settings.dart';
import '../vpn_controller.dart';
import '../aether_core.dart';

String coreTitle(CoreKind core, AppStrings s) => switch (core) {
  CoreKind.singbox => s.coreAuto,
  CoreKind.xray => s.coreXray,
  CoreKind.aether => s.coreAether,
  CoreKind.tor => s.coreTor,
  CoreKind.psiphon => s.corePsiphon,
  CoreKind.customProxy => s.coreCustom,
  CoreKind.chain => s.chainTitle,
};

String aetherProtocolLabel(AetherProtocol value, AppStrings s) =>
    switch (value) {
      AetherProtocol.masque => 'MASQUE · HTTP/3',
      AetherProtocol.wireguard => 'WireGuard',
      AetherProtocol.gool => s.pick(
        'gool · WARP در WARP',
        'gool · WARP-in-WARP',
      ),
      AetherProtocol.mim => s.pick('MASQUE در MASQUE', 'MASQUE-in-MASQUE'),
    };

String aetherScanLabel(AetherScan value, AppStrings s) => switch (value) {
  AetherScan.turbo => s.pick('سریع', 'Fast'),
  AetherScan.balanced => s.pick('متعادل', 'Balanced'),
  AetherScan.thorough => s.pick('کامل', 'Thorough'),
  AetherScan.verified => s.pick('تأییدشده', 'Verified'),
  AetherScan.ironclad => s.pick('فولادی', 'Ironclad'),
};

Future<void> pickCore(
  BuildContext context,
  VpnController c,
  AppStrings s,
) async {
  final core = await showModalBottomSheet<CoreKind>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 390, maxHeight: 540),
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(
              s.coreLabel,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: c.isConnected
                ? Text(
                    s.pick(
                      'تغییر هسته اتصال فعلی را قطع می‌کند.',
                      'Changing core disconnects the current tunnel.',
                    ),
                  )
                : null,
          ),
          for (final k in CoreKind.values)
            if (k != CoreKind.xray)
              ListTile(
                title: Text(coreTitle(k, s)),
                leading: Icon(
                  c.core == k
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                subtitle: k == CoreKind.singbox
                    ? Text(s.coreAutoDetail)
                    : k == CoreKind.aether && !c.aetherAvailable
                    ? Text(s.coreAetherMissing)
                    : null,
                enabled: !c.busy && !c.fetching && !c.isTransitioning,
                onTap: () => Navigator.pop(context, k),
              ),
        ],
      ),
    ),
  );
  if (core != null) await c.setCore(core);
}

class CoreOptions extends StatelessWidget {
  const CoreOptions(this.c, this.s, {super.key});
  final VpnController c;
  final AppStrings s;
  @override
  Widget build(BuildContext context) {
    Widget option(IconData icon, String title, String detail, String section) =>
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(
            c.canEditChain
                ? detail
                : s.pick(
                    'برای تغییر، ابتدا اتصال را قطع کنید.',
                    'Disconnect before editing.',
                  ),
          ),
          enabled: c.canEditChain,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => editCore(context, c, s, section),
        );
    return Column(
      children: [
        if (c.supportsFeeds)
          option(
            Icons.rss_feed,
            s.pick('اشتراک سرورها', 'Subscriptions'),
            c.source?.name ?? 'arsalanConfs',
            'feeds',
          ),
        if (c.usesTor && c.bundledTor)
          option(
            Icons.hub_outlined,
            s.pick('پل و پروتکل تور', 'Tor bridges & transport'),
            c.bridges.mode,
            'tor',
          ),
        if (c.usesPsiphon && c.psiphonSupported)
          option(
            Icons.tune,
            s.pick('پروتکل‌های سایفون', 'Psiphon protocols'),
            c.psi.mode.name,
            'psi',
          ),
        if (c.usesAether)
          option(
            Icons.public_rounded,
            s.aetherSettings,
            '${aetherProtocolLabel(c.aetherOptions.protocol, s)} · '
                '${aetherScanLabel(c.aetherOptions.scan, s)}',
            'aether',
          ),
      ],
    );
  }
}

Future<void> editCore(
  BuildContext context,
  VpnController c,
  AppStrings s,
  String section,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        section == 'psi' ? PsiphonSettings(c, s) : _Editor(c, s, section),
  ),
);

class _Editor extends StatefulWidget {
  const _Editor(this.c, this.s, this.section);
  final VpnController c;
  final AppStrings s;
  final String section;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  VpnController get c => widget.c;
  AppStrings get s => widget.s;
  late String mode = c.bridges.mode;
  late AetherProtocol aetherProtocol = c.aetherOptions.protocol;
  late AetherScan aetherScan = c.aetherOptions.scan;
  late bool aetherHttp2 = c.aetherOptions.http2;
  late bool aetherStrict = c.aetherOptions.strict;
  final name = TextEditingController(), url = TextEditingController();
  late final lines = TextEditingController(text: c.bridges.lines.join('\n'));
  String? error;
  bool pending = false;
  @override
  void dispose() {
    if (pending && widget.section == 'feeds') c.cancelImport();
    name.dispose();
    url.dispose();
    lines.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() task, {bool close = true}) async {
    if (pending || !c.canEditChain) return;
    setState(() {
      pending = true;
      error = null;
    });
    try {
      await task();
      if (mounted && close) Navigator.pop(context);
    } on FormatException catch (e) {
      final number = e.offset;
      error =
          (widget.section == 'feeds'
              ? s.pick(
                  'نشانی اشتراک یا کانفیگ معتبر نیست.',
                  'Invalid subscription or configuration.',
                )
              : s.pick('قالب پل نامعتبر است', 'Invalid bridge format')) +
          (number == null ? '' : ' · ${s.digits(number)}');
    } catch (_) {
      error = s.pick(
        'ذخیره انجام نشد. ورودی را بررسی کنید.',
        'Could not save. Check the input.',
      );
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> choose(Feed? feed) async {
    await run(() async {
      await c.chooseFeed(feed);
      if (c.error != null) {
        error = s.errorMessage(c.error!);
      } else {
        name.clear();
        url.clear();
      }
    }, close: false);
  }

  @override
  Widget build(BuildContext context) {
    final tor = widget.section == 'tor';
    final aether = widget.section == 'aether';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          aether
              ? s.aetherSettings
              : tor
              ? s.pick('پل‌های تور', 'Tor bridges')
              : '${coreTitle(c.core, s)} · ${s.pick("اشتراک‌ها", "Subscriptions")}',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  if (!c.canEditChain && !pending)
                    Text(
                      s.pick(
                        'ابتدا اتصال را قطع کنید.',
                        'Disconnect before editing.',
                      ),
                    ),
                  if (pending) const LinearProgressIndicator(),
                  if (pending && c.importing)
                    TextButton.icon(
                      icon: const Icon(Icons.stop_circle_outlined),
                      onPressed: c.cancelImport,
                      label: Text(s.pick('توقف دریافت اشتراک‌ها', 'Stop import')),
                    ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (tor) ...[
                    DropdownButton<String>(
                      value: mode,
                      isExpanded: true,
                      items: [
                        for (final value in TorBridges.modes)
                          DropdownMenuItem(
                            value: value,
                            child: Text(
                              value == 'direct'
                                  ? s.pick(
                                      'اتصال مستقیم بدون پل',
                                      'Direct, no bridge',
                                    )
                                  : value == 'mixed'
                                  ? s.pick(
                                      'ترکیبی · تشخیص خودکار',
                                      'Mixed · auto detect',
                                    )
                                  : value,
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        mode = value!;
                        lines.text = mode == c.bridges.mode
                            ? c.bridges.lines.join('\n')
                            : '';
                        error = null;
                      }),
                    ),
                    if (mode != 'direct') ...[
                      Text(
                        s.pick(
                          'هر پل را در یک خط با پروتکل انتخاب‌شده وارد کنید. حداکثر ۳۲ پل.',
                          'Paste one matching bridge per line, up to 32.',
                        ),
                      ),
                      if ([
                        'mixed',
                        'snowflake',
                        'obfs4',
                        'meek_lite',
                      ].contains(mode))
                        TextButton.icon(
                          icon: const Icon(Icons.public),
                          label: Text(
                            s.pick(
                              'استفاده از پل‌های عمومی',
                              'Use public bridges',
                            ),
                          ),
                          onPressed: () => run(() async {
                            final list = jsonDecode(
                              await rootBundle.loadString(
                                'assets/tor/public.json',
                              ),
                            );
                            if (mounted)
                              lines.text =
                                  (mode == 'mixed'
                                          ? (list as Map).values
                                                .whereType<List>()
                                                .expand((l) => l)
                                          : (list[mode] as List))
                                      .join('\n');
                          }, close: false),
                        ),
                      TextField(
                        controller: lines,
                        minLines: 5,
                        maxLines: 12,
                        textDirection: TextDirection.ltr,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          hintText: 'Bridge …',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ] else if (aether) ...[
                    DropdownButtonFormField<AetherProtocol>(
                      initialValue: aetherProtocol,
                      decoration: InputDecoration(labelText: s.aetherProtocol),
                      items: [
                        for (final value in AetherProtocol.values)
                          DropdownMenuItem(
                            value: value,
                            child: Text(aetherProtocolLabel(value, s)),
                          ),
                      ],
                      onChanged: (value) => setState(
                        () => aetherProtocol = value ?? aetherProtocol,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<AetherScan>(
                      initialValue: aetherScan,
                      decoration: InputDecoration(labelText: s.aetherScan),
                      items: [
                        for (final value in AetherScan.values)
                          DropdownMenuItem(
                            value: value,
                            child: Text(aetherScanLabel(value, s)),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => aetherScan = value ?? aetherScan),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: aetherHttp2,
                      // WireGuard has no HTTP carrier to move to.
                      onChanged: aetherProtocol == AetherProtocol.wireguard
                          ? null
                          : (value) => setState(() => aetherHttp2 = value),
                      title: Text(s.aetherHttp2),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: aetherStrict,
                      onChanged: (value) =>
                          setState(() => aetherStrict = value),
                      title: Text(s.aetherStrict),
                    ),
                  ] else ...[
                    for (final feed in <Feed?>[null, ...c.feeds])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(feed?.name ?? 'arsalanConfs'),
                        enabled: c.canEditChain && !pending,
                        leading: Icon(
                          feed?.id == c.source?.id
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                        ),
                        trailing: feed == null
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: s.pick(
                                  'حذف اشتراک',
                                  'Remove subscription',
                                ),
                                onPressed: pending
                                    ? null
                                    : () async {
                                        final yes = await showDialog<bool>(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: Text(
                                              s.pick(
                                                'حذف اشتراک؟',
                                                'Remove subscription?',
                                              ),
                                            ),
                                            content: Text(feed.name),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx, false),
                                                child: Text(
                                                  s.pick('انصراف', 'Cancel'),
                                                ),
                                              ),
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx, true),
                                                child: Text(
                                                  s.pick('حذف', 'Remove'),
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (mounted && yes == true)
                                          await run(
                                            () => c.removeFeed(feed),
                                            close: false,
                                          );
                                      },
                              ),
                        onTap: () => choose(feed),
                      ),
                    const Divider(),
                    Text(
                      s.pick(
                        'اشتراک جدید • فقط از منابع مورد اعتماد استفاده کنید.',
                        'New subscription • Use trusted providers only.',
                      ),
                    ),
                    TextField(
                      controller: name,
                      maxLength: 48,
                      decoration: InputDecoration(
                        labelText: s.pick('نام', 'Name'),
                      ),
                    ),
                    TextField(
                      controller: url,
                      textDirection: TextDirection.ltr,
                      minLines: 3,
                      maxLines: 7,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: s.pick(
                          'اشتراک‌ها یا کانفیگ‌ها',
                          'Subscriptions or configs',
                        ),
                        hintText: 'Name | https://…',
                        border: const OutlineInputBorder(),
                        helperMaxLines: 5,
                        helperText: s.pick(
                          'هر نشانی HTTPS را در خط جدا بنویسید. یا لینک‌های سرور، Base64، JSON یا تنظیمات WireGuard را اینجا بچسبانید.',
                          'Enter one HTTPS URL per line, optionally prefixed with a name and |. Or paste server links, Base64, JSON or WireGuard settings.',
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: pending || !c.canEditChain
                        ? null
                        : () {
                            if (tor) {
                              run(
                                () => c.saveBridges(
                                  TorBridges.parse(mode, lines.text),
                                ),
                              );
                            } else if (aether) {
                              run(
                                () => c.saveAetherOptions(
                                  AetherOptions(
                                    protocol: aetherProtocol,
                                    scan: aetherScan,
                                    http2:
                                        aetherHttp2 &&
                                        aetherProtocol !=
                                            AetherProtocol.wireguard,
                                    strict: aetherStrict,
                                  ),
                                ),
                              );
                            } else {
                              run(() async {
                                final text = url.text.trim();
                                final title = name.text.trim();
                                if (text.isEmpty) throw const FormatException();
                                final remote = RegExp(
                                  r'^\s*(?:[^|:\n]+\|\s*)?https://',
                                  multiLine: true,
                                  caseSensitive: false,
                                ).hasMatch(text);
                                final batch = remote
                                    ? Feed.fromLines(text, title, c.core.name)
                                    : [
                                        Feed.pasted(
                                          title.isEmpty
                                              ? s.pick(
                                                  'پیکربندی محلی',
                                                  'Local profile',
                                                )
                                              : title,
                                          text,
                                          c.core.name,
                                        ),
                                      ];
                                final count = await c.importFeeds(
                                  batch,
                                  content: remote ? null : text,
                                );
                                if (!mounted) return;
                                if (count == batch.length) {
                                  name.clear();
                                  url.clear();
                                }
                                final message = s.pick(
                                  'تعداد اشتراک‌های ذخیره‌شده',
                                  'Subscriptions saved',
                                );
                                final detail = count == 0 && c.error != null
                                    ? s.errorMessage(c.error!)
                                    : '$message · $count / ' +
                                          batch.length.toString();
                                if (count == 0) error = detail;
                                ScaffoldMessenger.of(
                                  context,
                                ).showSnackBar(SnackBar(content: Text(detail)));
                              }, close: false);
                            }
                          },
                    child: Text(
                      tor || aether
                          ? s.pick('ذخیره', 'Save')
                          : s.pick('بررسی و فعال‌سازی', 'Validate & activate'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
