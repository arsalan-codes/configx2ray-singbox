import 'dart:convert';
import 'dart:ffi';

import 'semver.dart';

/// Chooses the Android artifact for this device's ABI.
///
/// A universal build triples the download (and tripled the release upload,
/// which kept timing out). When the feed publishes a per-ABI build we take it;
/// otherwise the single `android` entry is used.
String androidAssetKey(UpdateManifest manifest, {Abi? abi}) {
  final current = abi ?? Abi.current();
  final specific = switch (current) {
    Abi.androidArm64 => 'android_arm64',
    Abi.androidArm => 'android_armv7',
    Abi.androidX64 => 'android_x64',
    _ => null,
  };
  if (specific != null && manifest.forPlatform(specific) != null) {
    return specific;
  }
  return 'android';
}

/// One downloadable artifact for a platform.
class PlatformRelease {
  const PlatformRelease({
    required this.url,
    required this.sha256,
    required this.size,
  });

  final Uri url;
  final String sha256;
  final int size;

  bool get isTrusted =>
      url.scheme == 'https' &&
      sha256.length == 64 &&
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256) &&
      size > 0;
}

/// Remote update description fetched from the project's release feed.
class UpdateManifest {
  const UpdateManifest({
    required this.latest,
    required this.releases,
    this.minimumSupported,
    this.publishedAt,
    this.notesFa = '',
    this.notesEn = '',
    this.releasePage,
  });

  final SemVer latest;
  final SemVer? minimumSupported;
  final DateTime? publishedAt;
  final String notesFa;
  final String notesEn;
  final Map<String, PlatformRelease> releases;
  final Uri? releasePage;

  static const maxBodyBytes = 64 * 1024;
  static const maxNotesLength = 4096;
  static const maxAssetBytes = 1600 * 1024 * 1024;

  /// Feed keys this client understands. Android is split per ABI so a phone
  /// downloads ~100 MB instead of a ~300 MB universal APK; `android` remains
  /// the fallback for feeds that publish a single build.
  static const _platformKeys = {
    'android',
    'android_arm64',
    'android_armv7',
    'android_x64',
    'windows',
  };

  PlatformRelease? forPlatform(String key) => releases[key];

  String notes(bool persian) {
    final primary = persian ? notesFa : notesEn;
    final fallback = persian ? notesEn : notesFa;
    return primary.isNotEmpty ? primary : fallback;
  }

  /// Returns null for anything that is not a strictly valid version-1 feed.
  static UpdateManifest? tryParse(String raw) {
    if (raw.length > maxBodyBytes) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final latest = SemVer.tryParse(decoded['latest']?.toString() ?? '');
      if (latest == null) return null;

      final minRaw = decoded['minimum_supported'];
      final minimum = minRaw == null ? null : SemVer.tryParse(minRaw.toString());

      final releases = <String, PlatformRelease>{};
      final rawReleases = decoded['platforms'];
      if (rawReleases is Map) {
        for (final entry in rawReleases.entries) {
          final key = entry.key.toString();
          if (!_platformKeys.contains(key)) continue;
          final value = entry.value;
          if (value is! Map) continue;
          final url = Uri.tryParse(value['url']?.toString() ?? '');
          final sha = value['sha256']?.toString() ?? '';
          final size = value['size'];
          if (url == null || size is! num) continue;
          final release = PlatformRelease(
            url: url,
            sha256: sha.toLowerCase(),
            size: size.toInt(),
          );
          if (!release.isTrusted || release.size > maxAssetBytes) continue;
          releases[key] = release;
        }
      }

      String notes(String key) {
        final value = decoded[key]?.toString() ?? '';
        return value.length <= maxNotesLength ? value : value.substring(0, maxNotesLength);
      }

      DateTime? published;
      final publishedRaw = decoded['published_at']?.toString();
      if (publishedRaw != null) published = DateTime.tryParse(publishedRaw);

      final page = Uri.tryParse(decoded['release_url']?.toString() ?? '');
      return UpdateManifest(
        latest: latest,
        minimumSupported: minimum,
        publishedAt: published,
        notesFa: notes('notes_fa'),
        notesEn: notes('notes_en'),
        releases: Map.unmodifiable(releases),
        releasePage: page != null && page.scheme == 'https' ? page : null,
      );
    } catch (_) {
      return null;
    }
  }
}
