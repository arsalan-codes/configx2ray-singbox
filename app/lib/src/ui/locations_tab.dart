import 'package:flutter/material.dart';

import '../health.dart';
import '../i18n/app_strings.dart';
import '../models/server_info.dart';
import '../theme.dart';
import '../vpn_controller.dart';
import 'health_badge.dart';
import 'chain_panel.dart';
import 'core_options.dart';
import 'widgets.dart';

enum LocationFilter { all, favorites }

enum LocationSort { smart, latency, name, servers }

/// Country-first location browser with favorites and server sheets.
class LocationsTab extends StatefulWidget {
  const LocationsTab({
    super.key,
    required this.controller,
    required this.strings,
  });

  final VpnController controller;
  final AppStrings strings;

  @override
  State<LocationsTab> createState() => _LocationsTabState();
}

class _LocationsTabState extends State<LocationsTab> {
  final _search = TextEditingController();
  LocationFilter _filter = LocationFilter.all;
  LocationSort _sort = LocationSort.smart;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final strings = widget.strings;
    if (controller.isChain) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [ChainPanel(controller: controller, strings: strings)],
      );
    }
    if (controller.isLocalProxyCore) {
      final message = switch (controller.core) {
        CoreKind.tor => strings.coreTorLocations,
        CoreKind.psiphon => strings.corePsiphonLocations,
        CoreKind.aether => strings.coreAetherLocations,
        _ => strings.coreCustomHint,
      };
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      );
    }
    final countries = _countries(controller, strings);
    final selectedCountry = controller.selectedServer?.countryCode;
    final servers = controller.availableServers.toList();
    final ready = servers.where((s) =>
        !controller.isQuarantined(s) && controller.delayOf(s) > 0).length;
    final canMeasure = controller.hasServers && !controller.probingDelays &&
        !controller.busy && !controller.fetching &&
        (controller.isConnected || (controller.isWindows && controller.core == CoreKind.singbox));

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 8, 8),
            child: Row(children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(strings.serversCount(servers.length),
                    style: Theme.of(context).textTheme.titleMedium),
                  Text(controller.probingDelays ? strings.latencyMeasuring :
                    controller.fetching ? strings.refreshing :
                    strings.pick('${strings.digits(ready)} سرور با تأخیر معتبر', '$ready with recent latency'),
                    style: Theme.of(context).textTheme.bodySmall),
                ],
              )),
              if (controller.supportsFeeds)
                IconButton(icon: const Icon(Icons.playlist_add),
                  tooltip: strings.pick('افزودن اشتراک', 'Add subscription'),
                  onPressed: controller.canEditChain ? () => editCore(context, controller, strings, 'feeds') : null),
              IconButton(icon: const Icon(Icons.speed_rounded),
                tooltip: strings.retestLatency,
                onPressed: canMeasure ? controller.refreshLatency : null),
              IconButton(icon: const Icon(Icons.sync_rounded),
                tooltip: strings.refreshServers,
                onPressed: controller.busy || controller.fetching || controller.probingDelays
                    ? null : controller.refresh),
            ]),
          ),
        ),
        if (controller.fetching || controller.probingDelays)
          const LinearProgressIndicator(minHeight: 2),
        if (controller.core == CoreKind.singbox)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 18, 4),
            child: Text(strings.pick(
              'تست سبک روی وای‌فای و شبکهٔ سیمی · برای سنجش دستی تا ۱۲ سرور، سرعت‌سنج را بزنید.',
              'Light checks on Wi-Fi and Ethernet. Tap the speedometer to test up to 12 servers.',
            ), style: Theme.of(context).textTheme.bodySmall),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: strings.searchServers,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: strings.close,
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              // Wrap keeps the pills side by side normally and lets the second
              // one drop to its own line when a large system font needs it.
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _FilterChip(
                      label: strings.all,
                      active: _filter == LocationFilter.all,
                      onTap: () => setState(() => _filter = LocationFilter.all),
                    ),
                    _FilterChip(
                      label: strings.favorites,
                      active: _filter == LocationFilter.favorites,
                      onTap: () =>
                          setState(() => _filter = LocationFilter.favorites),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<LocationSort>(
                tooltip: strings.sortBy,
                initialValue: _sort,
                onSelected: (value) => setState(() => _sort = value),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: LocationSort.smart,
                    child: Text(strings.sortSmart),
                  ),
                  PopupMenuItem(
                    value: LocationSort.latency,
                    child: Text(strings.sortLatency),
                  ),
                  PopupMenuItem(
                    value: LocationSort.name,
                    child: Text(strings.sortName),
                  ),
                  PopupMenuItem(
                    value: LocationSort.servers,
                    child: Text(strings.sortServers),
                  ),
                ],
                child: Container(
                  width: 36,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppColors.section,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Icon(
                    Icons.sort_rounded,
                    size: 17,
                    color: AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _AutomaticTile(controller: controller, strings: strings),
        ),
        const SizedBox(height: 6),
        if (countries.isEmpty)
          _EmptyState(
            title: _filter == LocationFilter.favorites
                ? strings.noFavorites
                : strings.noServersFound,
            hint: _filter == LocationFilter.favorites
                ? strings.noFavoritesHint
                : strings.noServersHint,
            icon: _filter == LocationFilter.favorites
                ? Icons.star_outline_rounded
                : Icons.public_off_rounded,
          )
        else
          for (final country in countries)
            _CountryTile(
              country: country,
              strings: strings,
              delay: _countryDelay(controller, country),
              quality: _qualityFor(controller, country),
              favorite: controller.isFavorite(country.code),
              selected: selectedCountry == country.code,
              onFavorite: () => controller.toggleFavorite(country.code),
              onTap: () => _openCountry(country),
            ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            strings.mobileDataNote,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.faint,
              height: 1.6,
            ),
          ),
        ),
      ],
    );
  }

  List<ServerCountry> _countries(VpnController controller, AppStrings strings) {
    final query = _query.trim().toLowerCase();
    final allowed = controller.core == CoreKind.xray
        ? controller.xrayTags.toSet()
        : null;
    final list = controller.catalog.countries.map((country) {
      if (allowed == null) return country;
      return ServerCountry(
        country.code,
        country.servers.where((server) => allowed.contains(server.tag)).toList(),
      );
    }).where((country) {
      if (country.servers.isEmpty) return false;
      if (_filter == LocationFilter.favorites &&
          !controller.isFavorite(country.code)) {
        return false;
      }
      if (query.isEmpty) return true;
      final name = country.name(strings.language).toLowerCase();
      final code = country.code.toLowerCase();
      final numberMatch = country.servers.any(
        (server) =>
            server.tag.toLowerCase().contains(query) ||
            server.number.toString() == query,
      );
      return name.contains(query) || code.contains(query) || numberMatch;
    }).toList();

    final feedRanks = <String, int>{
      for (final c in list)
        c.code: c.servers.where((s) => !controller.isQuarantined(s))
          .fold<int>(1 << 30, (rank, s) => s.feedRank < rank ? s.feedRank : rank),
    };
    final scores = {if (_sort == LocationSort.smart)
      for (final country in list) country.code: _countryScore(country)};
    list.sort((a, b) {
      switch (_sort) {
        case LocationSort.smart:
          final sa = scores[a.code];
          final sb = scores[b.code];
          if (sa == null && sb == null) return feedRanks[a.code]!.compareTo(feedRanks[b.code]!);
          if (sa == null) return 1;
          if (sb == null) return -1;
          return sa.compareTo(sb);
        case LocationSort.latency:
          final da = _countryDelay(controller, a);
          final db = _countryDelay(controller, b);
          if (da == 0 && db == 0) return a.code.compareTo(b.code);
          if (da == 0) return 1;
          if (db == 0) return -1;
          return da.compareTo(db);
        case LocationSort.name:
          return a.name(strings.language).compareTo(b.name(strings.language));
        case LocationSort.servers:
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : a.code.compareTo(b.code);
      }
    });
    return list;
  }

  int _countryDelay(VpnController controller, ServerCountry country) {
    var best = 0;
    for (final server in country.servers) {
      final delay = controller.delayOf(server);
      if (delay > 0 && (best == 0 || delay < best)) best = delay;
    }
    return best;
  }

  double? _countryScore(ServerCountry country) {
    double? best;
    for (final server in country.servers) {
      final score = widget.controller.scoreOf(server);
      if (score == null) continue;
      if (best == null || score < best) best = score;
    }
    return best;
  }

  HealthLabel _qualityFor(VpnController controller, ServerCountry country) {
    final best = controller.bestServerInCountry(country.code);
    if (best == null) return HealthLabel.unknown;
    return controller.healthLabelOf(best);
  }

  Future<void> _openCountry(ServerCountry country) async {
    final controller = widget.controller;
    final strings = widget.strings;
    // Best measured node first; unknown nodes stay reachable at the bottom
    // instead of being hidden.
    final ordered = [...country.servers]..sort((a, b) {
      final sa = controller.scoreOf(a);
      final sb = controller.scoreOf(b);
      if (sa == null && sb == null) {
        if (controller.isQuarantined(a) != controller.isQuarantined(b)) {
          return controller.isQuarantined(a) ? 1 : -1;
        }
        return a.feedRank.compareTo(b.feedRank);
      }
      if (sa == null) return 1;
      if (sb == null) return -1;
      final byScore = sa.compareTo(sb);
      return byScore != 0 ? byScore : a.number.compareTo(b.number);
    });
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    FlagBadge(server: country.servers.first, size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            country.name(strings.language),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            strings.serversCount(country.count),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.faint,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: strings.favorites,
                      onPressed: () => controller.toggleFavorite(country.code),
                      icon: Icon(
                        controller.isFavorite(country.code)
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        color: controller.isFavorite(country.code)
                            ? AppColors.mintDeep
                            : AppColors.star,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: ordered.length,
                  itemBuilder: (context, index) {
                    final server = ordered[index];
                    final selected = controller.selectedServerTag == server.tag;
                    return _ServerTile(
                      server: server,
                      strings: strings,
                      delay: controller.delayOf(server),
                      selected: selected,
                      recommended:
                          controller.recommendedServer?.tag == server.tag,
                      quality: controller.healthLabelOf(server),
                      quarantined: controller.isQuarantined(server),
                      mbps: controller.mbpsOf(server),
                      onTap: () async {
                        Navigator.of(sheetContext).pop();
                        await controller.selectServer(server);
                        if (!controller.isConnected && controller.error == null) {
                          await controller.connect();
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.mintDeep : Colors.white,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : AppColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _AutomaticTile extends StatelessWidget {
  const _AutomaticTile({required this.controller, required this.strings});

  final VpnController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final active = controller.isAutomatic;
    final recommended = controller.recommendedServer;
    return Material(
      color: active ? AppColors.softMint : Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => active && controller.isConnected && controller.core == CoreKind.singbox
            ? controller.chooseWorking() : controller.selectServer(null),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: active
                  ? AppColors.mint.withValues(alpha: 0.5)
                  : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: active ? Colors.white : AppColors.softMint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: AppColors.mintDeep,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            strings.fastestAutomatic,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (active) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.mintDeep,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              strings.automaticBadge,
                              style: const TextStyle(
                                fontSize: 9,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.automaticSubtitle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (recommended != null)
                DelayText(
                  milliseconds: controller.delayOf(recommended),
                  strings: strings,
                  fontSize: 12,
                ),
              const SizedBox(width: 6),
              Icon(
                active
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: active ? AppColors.mintDeep : AppColors.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountryTile extends StatelessWidget {
  const _CountryTile({
    required this.country,
    required this.strings,
    required this.delay,
    required this.quality,
    required this.favorite,
    required this.selected,
    required this.onTap,
    required this.onFavorite,
  });

  final ServerCountry country;
  final AppStrings strings;
  final int delay;
  final HealthLabel quality;
  final bool favorite;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              FlagBadge(
                server: country.servers.first,
                size: 42,
                selected: selected,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            country.name(strings.language),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (selected) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.softMint,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              strings.selected,
                              style: const TextStyle(
                                fontSize: 8.5,
                                color: AppColors.mintDeep,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.serversCount(country.count),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.faint,
                      ),
                    ),
                  ],
                ),
              ),
              DelayText(milliseconds: delay, strings: strings, fontSize: 12),
              const SizedBox(width: 6),
              Tooltip(
                message: healthLabelText(strings, quality),
                child: HealthBadge(
                  label: quality,
                  strings: strings,
                  showLabel: false,
                ),
              ),
              IconButton(
                onPressed: onFavorite,
                tooltip: strings.favorites,
                icon: Icon(
                  favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 20,
                  color: favorite ? AppColors.mintDeep : AppColors.star,
                ),
              ),
              Icon(
                rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
                size: 19,
                color: AppColors.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({
    required this.server,
    required this.strings,
    required this.delay,
    required this.selected,
    required this.recommended,
    required this.quality,
    required this.quarantined,
    required this.mbps,
    required this.onTap,
  });

  final ServerInfo server;
  final AppStrings strings;
  final int delay;
  final bool selected;
  final bool recommended;
  final HealthLabel quality;
  final bool quarantined;
  final double? mbps;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.softMint : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: Row(
            children: [
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 18,
                color: selected ? AppColors.mintDeep : AppColors.faint,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.server(server.number),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (recommended) ...[
                          Text(
                            strings.recommended,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.mintDeep,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (quarantined)
                          Text(
                            strings.unstable,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.danger,
                            ),
                          )
                        else
                          HealthBadge(label: quality, strings: strings),
                        if (server.duplicateCount > 0) ...[
                          const SizedBox(width: 8),
                          Tooltip(
                            message: strings.sameServerTooltip,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.section,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '×${strings.digits(server.duplicateCount + 1)}',
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: AppColors.muted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (mbps != null) ...[
                Text(
                  strings.throughput(mbps!),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 10, color: AppColors.muted),
                ),
                const SizedBox(width: 6),
              ],
              DelayStars(delay: delay, size: 13),
              const SizedBox(width: 8),
              DelayText(milliseconds: delay, strings: strings, fontSize: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.title,
    required this.hint,
    required this.icon,
  });

  final String title;
  final String hint;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      child: Column(
        children: [
          Icon(icon, size: 34, color: AppColors.faint),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
