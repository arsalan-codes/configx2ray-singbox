import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'manifest.dart';

class UpdateException implements Exception {
  const UpdateException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'UpdateException($code): $message';
}

/// Cooperative cancellation for a running download.
class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const UpdateException('cancelled', 'The download was cancelled.');
    }
  }
}

/// Fetches the release feed and downloads verified artifacts.
///
/// The feed must be HTTPS, every artifact needs a SHA-256 and an exact size,
/// and a body larger than [UpdateManifest.maxBodyBytes] is rejected before
/// parsing.
class UpdateService {
  UpdateService({http.Client? client, String? manifestUrl})
    : _client = client ?? http.Client(),
      manifestUrl = manifestUrl ?? defaultManifestUrl;

  static const defaultManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
    defaultValue:
        'https://github.com/arsalan-codes/configx2ray-singbox/releases/latest/download/app-update.json',
  );

  final http.Client _client;
  final String manifestUrl;

  Future<UpdateManifest> fetchManifest({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      return await _fetch(manifestUrl, timeout);
    } on UpdateException {
      if (manifestUrl != 'https://github.com/arsalan-codes/configx2ray-singbox/releases/latest/download/app-update.json') rethrow;
      return _fetch('https://raw.githubusercontent.com/arsalan-codes/configx2ray-singbox/main/dist/app-update.json', timeout);
    }
  }

  Future<UpdateManifest> _fetch(String location, Duration timeout) async {
    final uri = Uri.tryParse(location);
    if (uri == null || uri.scheme != 'https') {
      throw const UpdateException('invalid_url', 'The update feed must use HTTPS.');
    }
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(timeout);
    } on TimeoutException {
      throw const UpdateException('timeout', 'The update server timed out.');
    } catch (error) {
      throw UpdateException('network', 'Could not reach the update server: $error');
    }
    if (response.statusCode != 200) {
      throw UpdateException(
        'http_status',
        'The update server returned ${response.statusCode}.',
      );
    }
    if (response.bodyBytes.length > UpdateManifest.maxBodyBytes) {
      throw const UpdateException('manifest_too_large', 'The update feed is too large.');
    }
    final manifest = UpdateManifest.tryParse(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (manifest == null) {
      throw const UpdateException('invalid_manifest', 'The update feed is invalid.');
    }
    return manifest;
  }

  /// Downloads [release] into [directory]/[fileName], verifying size and hash.
  Future<File> download({
    required PlatformRelease release,
    required Directory directory,
    required String fileName,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async {
    await directory.create(recursive: true);
    final target = File('${directory.path}${Platform.pathSeparator}$fileName');
    cancelToken.throwIfCancelled();
    if (await verifyFile(target, release)) {
      cancelToken.throwIfCancelled();
      onProgress?.call(release.size, release.size);
      return target;
    }
    if (await target.exists()) {
      try {
        await target.delete();
      } catch (_) {
        // A stale file that cannot be removed will fail the write below.
      }
    }

    final request = http.Request('GET', release.url);
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw UpdateException(
        'http_status',
        'The download server returned ${response.statusCode}.',
      );
    }

    final total = response.contentLength ?? release.size;
    var received = 0;
    Digest? digest;
    final hashSink = sha256.startChunkedConversion(
      _DigestSink((value) => digest = value),
    );
    final output = target.openWrite();
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
        cancelToken.throwIfCancelled();
        received += chunk.length;
        if (received > release.size) {
          throw const UpdateException('size_mismatch', 'The download is larger than declared.');
        }
        output.add(chunk);
        hashSink.add(chunk);
        onProgress?.call(received, total);
      }
      await output.flush();
      await output.close();
    } catch (_) {
      try {
        await output.close();
      } catch (_) {}
      await _deleteQuietly(target);
      rethrow;
    }

    hashSink.close();
    if (received != release.size) {
      await _deleteQuietly(target);
      throw UpdateException(
        'size_mismatch',
        'Expected ${release.size} bytes but received $received.',
      );
    }
    if (digest == null || digest.toString() != release.sha256) {
      await _deleteQuietly(target);
      throw const UpdateException(
        'checksum_mismatch',
        'The downloaded file failed its checksum.',
      );
    }
    return target;
  }

  /// True when [file] exists with the exact size and SHA-256 declared by
  /// [release]. Used before trusting a file cached from an earlier attempt.
  Future<bool> verifyFile(File file, PlatformRelease release) async {
    try {
      if (!await file.exists()) return false;
      if (await file.length() != release.size) return false;
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString() == release.sha256;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best-effort cleanup; the caller never relies on it succeeding.
    }
  }
}

/// Collects the single digest emitted when the chunked hash is closed.
class _DigestSink implements Sink<Digest> {
  _DigestSink(this._onDigest);

  final void Function(Digest) _onDigest;

  @override
  void add(Digest data) => _onDigest(data);

  @override
  void close() {}
}
