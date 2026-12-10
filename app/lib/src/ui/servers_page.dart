import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../i18n/app_strings.dart';
import '../i18n/language.dart';
import '../i18n/locale_controller.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../vpn_controller.dart';
import 'widgets.dart';

/// Full server list grouped by country. Configs are never shown here.
class ServersPage extends StatefulWidget {
  const ServersPage({super.key, this.initialCountry});

  final String? initialCountry;

  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  late String? _country = widget.initialCountry;
  String _query = '';

  static String _normalize(String value) {
    return value
        .toLowerCase()
        .replaceAllMapped(
          RegExp('[۰-۹]'),
          (match) => '${match.group(0)!.codeUnitAt(0) - 0x06F0}',
        )
        .trim();
  }

  bool _matches(ServerCountry country, AppStrings strings) {
    final query = _normalize(_query);
    if (query.isEmpty) return true;
    if (_normalize(country.name(strings.language)).contains(query)) return true;
    if (country.name(AppLanguage.en).toLowerCase().contains(query)) {
      return true;
    }
    for (final server in country.servers) {
      if (server.number.toString().contains(query)) return true;
      if (server.numberLabel.contains(query)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VpnController>();
    final strings = context.watch<LocaleController>().strings;
    final catalog = controller.catalog;

    final countries = catalog.countries
        .where((country) => _country == null || country.code == _country)
        .where((country) => _matches(country, strings))
        .toList(growable: false);
    countries.sort(
      (a, b) => a
          .name(strings.language)
          .toLowerCase()
          .compareTo(b.name(strings.language).toLowerCase()),
    );

    final rows = <_Row>[];
    for (final country in countries) {
      rows.add(_HeaderRow(country));
      for (final server in country.servers) {
        rows.add(_ServerRow(server));
      }
    }

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              strings.servers,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              strings.serversAndCountries(catalog.count, catalog.countryCount),
              style: const TextStyle(fontSize: 11, color: AppColors.faint),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: strings.searchServers,
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: AppColors.faint,
                ),
              ),
            ),
          ),
          if (_country != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: InputChip(
                  avatar: Text(
                    flagEmoji(_country!),
                    style: const TextStyle(fontSize: 14),
                  ),
                  label: Text(
                    countryName(_country!, strings.language),
                    style: const TextStyle(fontSize: 12),
                  ),
                  onDeleted: () => setState(() => _country = null),
                  deleteIcon: const Icon(Icons.close_rounded, size: 16),
                  backgroundColor: AppColors.section,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _AutoRow(
                    controller: controller,
                    strings: strings,
                    onTap: () => controller.selectServer(null),
                  );
                }
                final row = rows[index - 1];
                if (row is _HeaderRow) {
                  return _CountryHeader(country: row.country, strings: strings);
                }
                final server = (row as _ServerRow).server;
                final selected = controller.selectedServerTag == server.tag;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ServerRow(
                      server: server,
                      strings: strings,
                      delay: controller.delayOf(server),
                      selected: selected,
                      showStars: false,
                      onTap: () => controller.selectServer(server),
                    ),
                    const Divider(height: 1, indent: 82),
                  ],
                );
              },
            ),
          ),
          Container(
            width: double.infinity,
            color: AppColors.section,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Text(
              strings.selectionHint,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: AppColors.faint),
            ),
          ),
        ],
      ),
    );
  }
}

sealed class _Row {
  const _Row();
}

class _HeaderRow extends _Row {
  const _HeaderRow(this.country);

  final ServerCountry country;
}

class _ServerRow extends _Row {
  const _ServerRow(this.server);

  final ServerInfo server;
}

class _AutoRow extends StatelessWidget {
  const _AutoRow({
    required this.controller,
    required this.strings,
    required this.onTap,
  });

  final VpnController controller;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = controller.activeServer;
    final subtitle = controller.isAutomatic && active != null
        ? '${countryName(active.countryCode, strings.language)} — '
              '${strings.server(active.number)}'
        : strings.automaticSubtitle;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: const BoxDecoration(
                      color: AppColors.softMint,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.bolt_rounded,
                      color: AppColors.mintDeep,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.automatic,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.faint,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (controller.isAutomatic)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: AppColors.mintDeep,
                      size: 22,
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
          ],
        ),
      ),
    );
  }
}

class _CountryHeader extends StatelessWidget {
  const _CountryHeader({required this.country, required this.strings});

  final ServerCountry country;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.section,
        border: Border(
          top: BorderSide(color: AppColors.border),
          bottom: BorderSide(color: AppColors.border),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Text(country.flag, style: const TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              country.name(strings.language),
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
          ),
          Text(
            strings.serversCount(country.count),
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
