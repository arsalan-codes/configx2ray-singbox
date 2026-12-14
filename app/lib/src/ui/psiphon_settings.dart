import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../psiphon_options.dart';
import '../transports.dart';
import '../vpn_controller.dart';

class PsiphonSettings extends StatefulWidget {
  const PsiphonSettings(this.controller, this.strings, {super.key});
  final VpnController controller;
  final AppStrings strings;
  @override
  State<PsiphonSettings> createState() => _PsiphonState();
}

class _PsiphonState extends State<PsiphonSettings> {
  PsiphonOptions get initial => widget.controller.psi;
  AppStrings get s => widget.strings;
  late PsiMode mode = initial.mode;
  late String country = initial.country;
  late bool aggressive = initial.aggressive,
      lan = initial.lan,
      builtIn = initial.builtIn;
  late final selected = initial.custom.toSet(), cdn = initial.cdn.toSet();
  late final socks = TextEditingController(text: initial.socks.toString());
  late final http = TextEditingController(text: initial.http.toString());
  String? error;
  static const card = Color(0xff24252c), light = Color(0xffa6c1f3);
  @override
  void dispose() {
    socks.dispose();
    http.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final options = PsiphonOptions(
      mode: mode,
      country: country,
      aggressive: aggressive,
      lan: lan,
      builtIn: builtIn,
      cdn: cdn,
      custom: selected.toList(),
      socks: int.tryParse(socks.text) ?? 0,
      http: int.tryParse(http.text) ?? 0,
    );
    try {
      options.validate();
      if (!widget.controller.canEditChain) throw StateError('busy');
      await widget.controller.savePsi(options);
      if (mounted) Navigator.pop(context);
    } on FormatException catch (e) {
      setState(
        () => error = e.message == 'ports'
            ? s.pick(
                'دو پورت متفاوت از ۱۰۲۴ تا ۶۵۵۳۵ به‌جز ۲۰۸۰ و ۹۰۹۰ وارد کنید.',
                'Choose distinct ports from 1024–65535 except 2080 and 9090.',
              )
            : s.pick(
                'حداقل یک پروتکل انتخاب کنید.',
                'Select at least one protocol.',
              ),
      );
    } catch (_) {
      if (mounted)
        setState(
          () => error = s.pick(
            'ابتدا اتصال را قطع کنید.',
            'Disconnect before saving.',
          ),
        );
    }
  }

  Widget group(String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 9),
        child: Text(
          title,
          style: const TextStyle(
            color: Color(0xffb6b7c1),
            fontSize: 12,
            letterSpacing: .5,
          ),
        ),
      ),
      Material(
        color: card,
        borderRadius: BorderRadius.circular(19),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: ListTile.divideTiles(
            context: context,
            tiles: rows,
            color: Colors.white24,
          ).toList(),
        ),
      ),
    ],
  );

  Widget port(String name, TextEditingController controller) => ListTile(
    title: Text(name),
    trailing: SizedBox(
      width: 88,
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.end,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(5),
        ],
        decoration: const InputDecoration(
          border: InputBorder.none,
          hintText: 'Auto',
        ),
      ),
    ),
  );

  Future<void> chooseCountry() async {
    const regions =
        'AE AR AT AU BE BG BR CA CH CL CO CR CZ DE DK EE ES FI FR GB GR HK HR HU ID IE IL IN IS IT JP KE KR LT LV MD MX MY NL NO NZ PH PL PT RO RS SE SG SK TH TR TW UA US VN ZA';
    final value = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: card,
      builder: (context) => SafeArea(
        child: ListView(
          children: [
            for (final code in ['', ...regions.split(' ')])
              ListTile(
                leading: Text(code.isEmpty ? '🌐' : flagEmoji(code)),
                textColor: Colors.white,
                title: Text(
                  code.isEmpty
                      ? s.automatic
                      : '${countryName(code, s.language)}  $code',
                ),
                trailing: country == code
                    ? const Icon(Icons.check, color: light)
                    : null,
                onTap: () => Navigator.pop(context, code),
              ),
          ],
        ),
      ),
    );
    if (mounted && value != null) setState(() => country = value);
  }

  @override
  Widget build(BuildContext context) {
    final front = mode == PsiMode.cdn_fronting;
    const background = Color(0xff19191e);
    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: const ColorScheme.dark(primary: light, surface: card),
        textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Vazirmatn'),
      ),
      child: Scaffold(
        backgroundColor: background,
        appBar: AppBar(
          backgroundColor: background,
          foregroundColor: Colors.white,
          title: Text(s.pick('تنظیمات سایفون', 'Psiphon Settings')),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 22),
                      children: [
                        Text(
                          s.pick(
                            'تنظیمات را ذخیره کنید و از خانه سایفون را روشن کنید.',
                            'Save your settings, then turn on Psiphon from Home.',
                          ),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                        group(s.pick('اتصال', 'CONNECTION'), [
                          ListTile(
                            title: Text(s.pick('کشور', 'Country')),
                            onTap: chooseCountry,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  country.isEmpty
                                      ? '🌐 ${s.automaticBadge}'
                                      : '${flagEmoji(country)} $country',
                                ),
                                const Icon(Icons.chevron_right),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              children: [
                                Text(s.pick('پروتکل', 'Protocol*')),
                                DropdownButtonHideUnderline(
                                  child: DropdownButton<PsiMode>(
                                    key: const ValueKey('psi-mode'),
                                    value: mode,
                                    dropdownColor: const Color(0xff2b2e35),
                                    borderRadius: BorderRadius.circular(14),
                                    items: [
                                      for (final v in PsiMode.values)
                                        DropdownMenuItem(
                                          value: v,
                                          child: Text(
                                            v.name,
                                            style: const TextStyle(
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                    ],
                                    onChanged: (v) => setState(() {
                                      mode = v!;
                                      error = null;
                                    }),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SwitchListTile(
                            title: Text(s.pick('اتصال تهاجمی', 'Aggressive')),
                            value: aggressive,
                            subtitle: aggressive
                                ? Text(
                                    s.pick(
                                      'مصرف باتری و اینترنت بیشتر می‌شود.',
                                      'Uses more power and data.',
                                    ),
                                  )
                                : null,
                            onChanged: (v) => setState(() => aggressive = v),
                          ),
                        ]),
                        if (mode == PsiMode.conduit)
                          Text(
                            s.pick(
                              'Conduit به کارگزار و پشتیبانی WebRTC در شبکهٔ سایفون نیاز دارد.',
                              'Conduit requires a reachable broker and WebRTC support from Psiphon.',
                            ),
                          ),
                        if (mode == PsiMode.custom)
                          group(
                            s.pick('پروتکل‌های سفارشی', 'CUSTOM PROTOCOLS'),
                            [
                              for (final protocol in psiphonProtocols)
                                CheckboxListTile(
                                  title: Text(
                                    protocol,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  value: selected.contains(protocol),
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      selected.add(protocol);
                                    } else {
                                      selected.remove(protocol);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        group(s.pick('پورت‌ها و شبکه', 'PORTS & NETWORK'), [
                          port(s.pick('پورت SOCKS', 'SOCKS port'), socks),
                          port(s.pick('پورت HTTP', 'HTTP port'), http),
                          SwitchListTile(
                            title: Text(
                              s.pick('اشتراک در شبکهٔ محلی', 'Allow LAN'),
                            ),
                            value: lan,
                            subtitle: lan
                                ? Text(
                                    s.pick(
                                      'پراکسی بدون رمز برای سایر دستگاه‌های شبکه باز است.',
                                      'Devices on this network can use the proxies without a password.',
                                    ),
                                  )
                                : null,
                            onChanged: (v) => setState(() => lan = v),
                          ),
                        ]),
                        group('CDN FRONTING', [
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  front
                                      ? s.pick(
                                          'پروتکل‌های CDN',
                                          'CDN protocols',
                                        )
                                      : s.pick(
                                          'پروتکل cdn_fronting را انتخاب کنید.',
                                          'Select cdn_fronting to enable.',
                                        ),
                                ),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    for (final name
                                        in PsiphonOptions.fronting.keys)
                                      FilterChip(
                                        label: Text(name),
                                        selected: cdn.contains(name),
                                        onSelected: !front
                                            ? null
                                            : (v) => setState(() {
                                                if (v) {
                                                  cdn.add(name);
                                                } else {
                                                  cdn.remove(name);
                                                }
                                              }),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          SwitchListTile(
                            title: Text(
                              s.pick(
                                'رد کردن بررسی گواهی',
                                'Skip cert verification',
                              ),
                            ),
                            subtitle: Text(
                              s.pick(
                                'هستهٔ رسمی این گزینه را ارائه نمی‌کند.',
                                'Unavailable in the official core.',
                              ),
                            ),
                            value: false,
                            onChanged: null,
                          ),
                          SwitchListTile(
                            title: Text(
                              s.pick(
                                'افزودن تنظیمات داخلی',
                                'Add built-in configs',
                              ),
                            ),
                            value: builtIn,
                            onChanged: (v) => setState(() => builtIn = v),
                          ),
                        ]),
                      ],
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        error!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffbd3731),
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: save,
                      child: Text(
                        s.pick('ذخیره تنظیمات سایفون', 'Save Psiphon Settings'),
                      ),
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
