import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:crypto/crypto.dart';
import 'proxy_core.dart';
import 'share_import.dart';
import 'errors.dart';
import 'profile_tuning.dart';

class Feed {
  const Feed(this.name, this.url, this.core);
  final String name, url, core;
  bool get local => url.startsWith('local:');
  factory Feed.pasted(String name, String content, String core) =>
      Feed(name, 'local:${sha256.convert(utf8.encode(content))}', core);

  /// Accept either one subscription per line or "display name | https://…".
  static List<Feed> fromLines(String input, String name, String core) {
    final feeds = <String, Feed>{};
    for (final line in const LineSplitter().convert(input)) {
      final text = line.trim();
      if (text.isEmpty || text.startsWith('#')) continue;
      final split = text.indexOf('|');
      final link = text.substring(split + 1).trim();
      final uri = Uri.tryParse(link);
      if (uri == null ||
          !uri.isScheme('https') ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty)
        throw const FormatException();
      final title = split >= 0
          ? text.substring(0, split).trim()
          : name.isEmpty
          ? uri.host
          : feeds.isEmpty
          ? name
          : '$name ${feeds.length + 1}';
      if (title.isEmpty || title.length > 80 || feeds.length >= 32)
        throw const FormatException();
      feeds[link] = Feed(title, link, core);
    }
    if (feeds.isEmpty) throw const FormatException();
    return feeds.values.toList();
  }

  String get id => sha256.convert(utf8.encode('$core|$url')).toString();
  Map<String, String> toJson() => {'name': name, 'url': url, 'core': core};
  static List<Feed> restore(String? value) {
    try {
      return [
        for (final row in jsonDecode(value ?? '[]') as List)
          Feed(row['name'], row['url'], row['core']),
      ];
    } catch (_) {
      return [];
    }
  }
}

const defaultSubscriptionUrl =
    'https://raw.githubusercontent.com/arsalan-codes/configx2ray-singbox/main/dist/arsalanConfs.json';

/// A downloaded and validated sing-box profile together with its metadata.
class ProfileBundle {
  const ProfileBundle({
    required this.json,
    required this.name,
    required this.nodes,
    required this.updatedAt,
  });

  final String json;
  final String name;
  final int nodes;
  final DateTime updatedAt;
}

/// Downloads, validates and persists the sing-box profile.
///
/// The raw JSON is kept verbatim whenever the source already is a sing-box
/// profile, so fields the app does not know about survive untouched. Clash
/// YAML, Base64 and link-list subscriptions are delegated to the plugin parser.
class SubscriptionRepository {
  SubscriptionRepository({http.Client? client, String? url})
    : _client = client ?? http.Client(),
      _url = url ?? defaultSubscriptionUrl;

  final http.Client _client;
  final String _url;

  static const _cacheProfileId = 1;

  Future<ProfileBundle> loadRemote({Feed? source, Future<void>? abort}) async {
    if (source != null && source.local) {
      final stored = await readCachedProfile(source: source);
      if (stored == null)
        throw const SubscriptionException(AppError(AppErrorKind.noProfile));
      return ProfileBundle(
        json: stored,
        name: source.name,
        nodes: _countNodes(jsonDecode(stored)),
        updatedAt: DateTime.now(),
      );
    }
    final uri = Uri.tryParse((source?.url ?? _url).trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !(source == null && uri.isScheme('http') || uri.isScheme('https'))) {
      throw const SubscriptionException(AppError(AppErrorKind.invalidUrl));
    }
    // A trickle of bytes can evade per-packet timeouts indefinitely.
    final deadline = Completer<void>();
    final limit = Timer(const Duration(seconds: 35), () => deadline.complete());
    final cancelled = Future.any<void>([
      deadline.future,
      if (abort != null) abort,
    ]);
    try {
      final response = await _client
          .send(http.AbortableRequest('GET', uri, abortTrigger: cancelled))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.listen(null).cancel();
        throw SubscriptionException(
          AppError(AppErrorKind.httpStatus, statusCode: response.statusCode),
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > 12 * 1024 * 1024) {
          throw const SubscriptionException(
            AppError(AppErrorKind.unsupportedFormat),
          );
        }
        bytes.addAll(chunk);
      }
      final body = utf8.decode(bytes, allowMalformed: true);
      if (source != null) return importText(body, source.name);
      return _parse(body);
    } on SubscriptionException {
      rethrow;
    } catch (_) {
      throw const SubscriptionException(AppError(AppErrorKind.network));
    } finally {
      limit.cancel();
    }
  }

  static Future<Map<String, dynamic>> _convert(String text) async {
    final data = RegExp(r'^[a-zA-Z0-9+.-]+://').hasMatch(text)
        ? base64Encode(utf8.encode(text))
        : text;
    return (await SingBoxConfigProvider.provide(data)).toJson();
  }

  // A third-party subscription supplies nodes only. Never accept its
  // controller, routing rules, file paths, listeners or executable plugins.
  static Future<ProfileBundle> importText(String body, String name) async {
    try {
      if (body.length > 12 * 1024 * 1024) throw const FormatException();
      final text = ShareImport.decode(body);
      final Map data;
      if (text.startsWith('[Interface]')) {
        data = {
          'endpoints': [ShareImport.wgQuick(text)],
        };
      } else if (text.startsWith('{') || text.startsWith('[')) {
        final parsed = jsonDecode(text);
        data = parsed is List
            ? {'outbounds': parsed}
            : parsed is Map && parsed.containsKey('type')
            ? {
                'outbounds': [parsed],
              }
            : parsed as Map;
      } else if (RegExp(
        r'^[a-zA-Z0-9+.-]+://',
        multiLine: true,
      ).hasMatch(text)) {
        data = await Isolate.run(() => ShareImport.links(text));
      } else {
        data = await _convert(text);
      }
      const types = {
        'vmess',
        'vless',
        'trojan',
        'shadowsocks',
        'socks',
        'http',
        'hysteria',
        'hysteria2',
        'tuic',
        'anytls',
        'shadowtls',
        'naive',
        'ssh',
      };
      final nodes = <Map<String, dynamic>>[];
      final tags = <String>{'direct', 'external', 'GLOBAL'};
      final raw = <dynamic>[
        ...?data['outbounds'] as List?,
        ...?data['endpoints'] as List?,
      ];
      for (final node in raw.whereType<Map<String, dynamic>>()) {
        if (node['type'] == 'wireguard') {
          try {
            final endpoint = ShareImport.wireguard(node);
            var tag = endpoint['tag'].toString();
            if (tag.isEmpty) tag = 'WireGuard';
            var i = 1;
            while (!tags.add(tag)) {
              tag = 'WireGuard #${++i}';
            }
            nodes.add({...endpoint, 'tag': tag});
          } catch (_) {}
          continue;
        }
        if (!types.contains(node['type']) ||
            node['server'] is! String ||
            (node['server'] as String).trim().isEmpty ||
            node['server_port'] is! int ||
            node['server_port'] < 1 ||
            node['server_port'] > 65535 ||
            RegExp(
              r'"(?:[^"]*_path|plugin|detour|bind_interface|routing_mark|domain_resolver)"\s*:',
            ).hasMatch(jsonEncode(node)))
          continue;
        final base = node['tag']?.toString().trim();
        var tag = base == null || base.isEmpty
            ? 'Node ${nodes.length + 1}'
            : base;
        var index = 1;
        while (!tags.add(tag)) {
          tag = '$base #${++index}';
        }
        nodes.add({...node, 'tag': tag});
      }
      if (nodes.isEmpty) throw const FormatException();
      final config = LocalProxyCore.routedProfile(
        endpoints: nodes.where((n) => n['type'] == 'wireguard').toList(),
        outbounds: [
          {
            'type': 'selector',
            'tag': 'external',
            'default': nodes.first['tag'],
            'outbounds': [for (final node in nodes) node['tag']],
          },
          ...nodes.where((n) => n['type'] != 'wireguard'),
          {'type': 'direct', 'tag': 'direct'},
        ],
      );
      return ProfileBundle(
        json: config,
        name: name,
        nodes: nodes.length,
        updatedAt: DateTime.now(),
      );
    } catch (_) {
      throw const SubscriptionException(
        AppError(AppErrorKind.unsupportedFormat),
      );
    }
  }

  Future<String> _path(Feed? source) async {
    if (source == null) return CoreStorage().getProfilePath(_cacheProfileId);
    final dir = await CoreStorage().getStorageDirectory();
    await dir.create(recursive: true);
    return p.join(dir.path, 'feed-${source.id}.json');
  }

  Future<void> deleteCache(Feed source) async {
    final file = File(await _path(source));
    if (await file.exists()) await file.delete();
  }

  /// Reads the cached profile written by the last successful import.
  Future<String?> readCachedProfile({Feed? source}) async {
    try {
      final path = await _path(source);
      final file = File(path);
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      return text.trim().isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedProfile(String json, {Feed? source}) async {
    final path = await _path(source);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(json, flush: true);
    await tmp.rename(path);
  }

  /// Writes [json] to the file the native side reads and points it there.
  ///
  /// Android resolves `using_config` to `<dir>/using_config.json`; Windows does
  /// the same and also bakes that path into the installed system service, so
  /// the file must exist before the first connect. The engine receives a tuned
  /// copy ([ProfileTuning]); the stored profile stays verbatim.
  Future<void> prepareForEngine(String json, String profileName) async {
    final core = CoreStorage();
    final dir = await core.getStorageDirectory();
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, 'using_config.json'));
    await target.writeAsString(ProfileTuning.clientProfile(json), flush: true);
    core.setUsingConfig(dir.path);
    core.setSelectedProfileName(profileName);
  }

  Future<ProfileBundle> _parse(String body) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const SubscriptionException(AppError(AppErrorKind.emptyResponse));
    }
    if (trimmed.startsWith('{')) {
      // Inspect off the UI isolate: the profile is decoded once for validation
      // and once more for the catalog, and neither pass should jank a frame.
      final nodes = await Isolate.run(() => _inspectProfile(trimmed));
      if (nodes != null) {
        return ProfileBundle(
          json: trimmed,
          name: 'arsalanConfs',
          nodes: nodes,
          updatedAt: DateTime.now(),
        );
      }
    }

    try {
      final result = await _convert(trimmed);
      return ProfileBundle(
        json: const JsonEncoder.withIndent('  ').convert(result),
        name: 'arsalanConfs',
        nodes: _countNodes(result),
        updatedAt: DateTime.now(),
      );
    } catch (_) {
      throw const SubscriptionException(
        AppError(AppErrorKind.unsupportedFormat),
      );
    }
  }

  static bool _looksLikeProfile(Map<String, dynamic> map) {
    final outbounds = map['outbounds'];
    return map['inbounds'] is List &&
        outbounds is List &&
        outbounds.length >= 2;
  }

  /// Returns the node count for a valid sing-box profile, or null when the
  /// body is not JSON we should keep verbatim.
  static int? _inspectProfile(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && _looksLikeProfile(decoded)) {
        return _countNodes(decoded);
      }
    } catch (_) {
      // Not JSON: fall through to the plugin parser (Base64/YAML).
    }
    return null;
  }

  static int _countNodes(Map<String, dynamic> map) {
    const groups = {'selector', 'urltest', 'direct', 'block', 'dns', 'tor'};
    final outbounds = (map['outbounds'] as List).whereType<Map>();
    final endpoints = (map['endpoints'] as List?)?.whereType<Map>() ?? const [];
    return outbounds.where((o) => !groups.contains(o['type'])).length +
        endpoints.length;
  }
}
