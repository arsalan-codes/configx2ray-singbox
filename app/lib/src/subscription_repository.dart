import 'dart:convert';
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Subscription used when the app has no saved preference.
const defaultSubscriptionUrl =
    'https://raw.githubusercontent.com/arsalan-codes/configx2ray-singbox/main/dist/arsalanConfs.json';

/// A downloaded and validated sing-box profile together with its metadata.
class ProfileBundle {
  const ProfileBundle({
    required this.json,
    required this.name,
    required this.sourceLabel,
    required this.nodes,
    required this.updatedAt,
  });

  final String json;
  final String name;
  final String sourceLabel;
  final int nodes;
  final DateTime updatedAt;
}

/// User-facing failure while importing a subscription.
class SubscriptionException implements Exception {
  const SubscriptionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Downloads, validates and persists the sing-box profile.
///
/// The raw JSON is kept verbatim whenever the source already is a sing-box
/// profile, so fields the app does not know about survive untouched. Clash
/// YAML, Base64 and link-list subscriptions are delegated to the plugin parser.
class SubscriptionRepository {
  SubscriptionRepository({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _cacheProfileId = 1;

  Future<ProfileBundle> loadRemote(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const SubscriptionException('آدرس اشتراک معتبر نیست (باید http یا https باشد).');
    }
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'Accept': '*/*'})
          .timeout(const Duration(seconds: 30));
    } on Exception catch (e) {
      throw SubscriptionException('اتصال به سرور اشتراک ناموفق بود: ${_short(e)}');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SubscriptionException('سرور اشتراک کد ${response.statusCode} برگرداند.');
    }
    return _parse(
      utf8.decode(response.bodyBytes, allowMalformed: true),
      uri: uri,
      sourceLabel: 'اشتراک آنلاین',
    );
  }

  Future<ProfileBundle> loadFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const SubscriptionException('فایل انتخاب‌شده پیدا نشد.');
    }
    final body = await file.readAsString();
    return _parse(
      body,
      uri: Uri.file(file.absolute.path),
      sourceLabel: p.basename(path),
    );
  }

  /// Reads the cached profile written by the last successful import.
  Future<String?> readCachedProfile() async {
    try {
      final path = await CoreStorage().getProfilePath(_cacheProfileId);
      final file = File(path);
      if (!await file.exists()) return null;
      final text = await file.readAsString();
      return text.trim().isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedProfile(String json) async {
    final path = await CoreStorage().getProfilePath(_cacheProfileId);
    await File(path).writeAsString(json, flush: true);
  }

  /// Writes [json] to the file the native side reads and points it there.
  ///
  /// Android resolves `using_config` to `<dir>/using_config.json`; Windows does
  /// the same and also bakes that path into the installed system service, so
  /// the file must exist before the first connect.
  Future<void> prepareForEngine(String json, String profileName) async {
    final core = CoreStorage();
    final dir = await core.getStorageDirectory();
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, 'using_config.json'));
    await target.writeAsString(json, flush: true);
    core.setUsingConfig(dir.path);
    core.setSelectedProfileName(profileName);
  }

  Future<ProfileBundle> _parse(
    String body, {
    required Uri uri,
    required String sourceLabel,
  }) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const SubscriptionException('پاسخ اشتراک خالی است.');
    }
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic> && _looksLikeProfile(decoded)) {
          return ProfileBundle(
            json: const JsonEncoder.withIndent('  ').convert(decoded),
            name: 'arsalanConfs',
            sourceLabel: sourceLabel,
            nodes: _countNodes(decoded),
            updatedAt: DateTime.now(),
          );
        }
      } on FormatException {
        // Not JSON: fall through to the plugin parser (Base64/YAML).
      }
    }

    try {
      final result = await ProfileService().fetchAndParse(link: uri);
      return ProfileBundle(
        json: const JsonEncoder.withIndent('  ')
            .convert(result.singBox.toJson()),
        name: result.name.isEmpty ? 'arsalanConfs' : result.name,
        sourceLabel: sourceLabel,
        nodes: result.outboundsCount,
        updatedAt: DateTime.now(),
      );
    } catch (e) {
      throw SubscriptionException(
        'فرمت اشتراک پشتیبانی نمی‌شود (فقط sing-box JSON، Clash YAML یا Base64). ${_short(e)}',
      );
    }
  }

  static bool _looksLikeProfile(Map<String, dynamic> map) {
    final outbounds = map['outbounds'];
    return map['inbounds'] is List &&
        outbounds is List &&
        outbounds.length >= 2;
  }

  static int _countNodes(Map<String, dynamic> map) {
    const groups = {'selector', 'urltest', 'direct', 'block', 'dns', 'tor'};
    final outbounds = (map['outbounds'] as List).whereType<Map>();
    final endpoints = (map['endpoints'] as List?)?.whereType<Map>() ?? const [];
    return outbounds.where((o) => !groups.contains(o['type'])).length +
        endpoints.length;
  }

  static String _short(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '');
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }
}
