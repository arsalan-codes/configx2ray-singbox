import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'errors.dart';
import 'profile_tuning.dart';

/// Subscription used by the app; the user never sees or edits this value.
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

  Future<ProfileBundle> loadRemote() async {
    final uri = Uri.tryParse(_url.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const SubscriptionException(AppError(AppErrorKind.invalidUrl));
    }
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'Accept': '*/*'})
          .timeout(const Duration(seconds: 30));
    } on Exception {
      throw const SubscriptionException(AppError(AppErrorKind.network));
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SubscriptionException(
        AppError(AppErrorKind.httpStatus, statusCode: response.statusCode),
      );
    }
    return _parse(
      utf8.decode(response.bodyBytes, allowMalformed: true),
      uri: uri,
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

  Future<ProfileBundle> _parse(String body, {required Uri uri}) async {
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
      final result = await ProfileService().fetchAndParse(link: uri);
      return ProfileBundle(
        json: const JsonEncoder.withIndent('  ')
            .convert(result.singBox.toJson()),
        name: 'arsalanConfs',
        nodes: result.outboundsCount,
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
