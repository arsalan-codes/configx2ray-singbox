import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/app_strings.dart';
import '../subscription_repository.dart';
import '../transports.dart';
import '../vpn_controller.dart';

String coreTitle(CoreKind core, AppStrings s) => switch (core) {
  CoreKind.singbox => s.coreSingbox,
  CoreKind.xray => s.coreXray,
  CoreKind.tor => s.coreTor,
  CoreKind.psiphon => s.corePsiphon,
  CoreKind.customProxy => s.coreCustom,
  CoreKind.chain => s.chainTitle,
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
            ListTile(
              title: Text(coreTitle(k, s)),
              leading: Icon(
                c.core == k
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              enabled:
                  !c.busy &&
                  !c.fetching &&
                  !c.isTransitioning &&
                  (k != CoreKind.xray || c.xrayAvailable),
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
            c.protocols.isEmpty
                ? s.pick('خودکار', 'Automatic')
                : c.protocols.join(', '),
            'psi',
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
) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => _Editor(c, s, section)));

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
  late final selected = c.protocols.toSet();
  final name = TextEditingController(), url = TextEditingController();
  late final lines = TextEditingController(text: c.bridges.lines.join('\n'));
  String? error;
  bool pending = false;
  @override
  void dispose() {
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
          s.pick('قالب پل نامعتبر است', 'Invalid bridge format') +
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
    final tor = widget.section == 'tor', psi = widget.section == 'psi';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tor
              ? s.pick('پل‌های تور', 'Tor bridges')
              : psi
              ? 'Psiphon'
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
                      if (['snowflake', 'obfs4', 'meek_lite'].contains(mode))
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
                              lines.text = (list[mode] as List).join('\n');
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
                  ] else if (psi) ...[
                    Text(
                      s.pick(
                        'بدون انتخاب، سایفون خودکار تصمیم می‌گیرد. پشتیبانی سرور لازم است. WebRTC به کارگزار سازگار نیاز دارد.',
                        'Leave empty for automatic selection. Availability depends on servers. WebRTC also requires broker settings.',
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(selected.clear),
                      child: Text(s.pick('خودکار', 'Automatic')),
                    ),
                    for (final protocol in psiphonProtocols)
                      CheckboxListTile(
                        value: selected.contains(protocol),
                        title: Text(
                          protocol,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 13),
                        ),
                        onChanged: (yes) => setState(() {
                          if (yes == true) {
                            selected.add(protocol);
                          } else {
                            selected.remove(protocol);
                          }
                        }),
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
                        trailing: feed == null || feed.id == c.source?.id
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () =>
                                    run(() => c.removeFeed(feed), close: false),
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
                      keyboardType: TextInputType.url,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(labelText: 'HTTPS URL'),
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
                            } else if (psi) {
                              run(() => c.saveProtocols(selected));
                            } else {
                              if (name.text.trim().isEmpty ||
                                  !url.text.trim().startsWith('https://')) {
                                setState(
                                  () => error = s.pick(
                                    'نام و نشانی HTTPS را وارد کنید.',
                                    'Enter a name and HTTPS URL.',
                                  ),
                                );
                                return;
                              }
                              choose(
                                Feed(
                                  name.text.trim(),
                                  url.text.trim(),
                                  c.core.name,
                                ),
                              );
                            }
                          },
                    child: Text(
                      tor || psi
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
