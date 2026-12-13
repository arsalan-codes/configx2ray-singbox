import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:arsalan_confs/src/i18n/app_strings.dart';
import 'package:arsalan_confs/src/update/manifest.dart';
import 'package:arsalan_confs/src/update/semver.dart';
import 'package:arsalan_confs/src/update/update_controller.dart';
import 'package:arsalan_confs/src/update/update_service.dart';
import 'package:arsalan_confs/src/update/windows_updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

String _feed({
  String latest = '0.6.0',
  String androidUrl = 'https://example.com/DoomVpn-0.6.0.apk',
  String sha = _sha,
  int size = 1024,
}) {
  return jsonEncode({
    'latest': latest,
    'minimum_supported': '0.4.0',
    'published_at': '2026-12-11T10:00:00Z',
    'notes_fa': 'به‌روزرسانی فارسی',
    'notes_en': 'English notes',
    'platforms': {
      'android': {'url': androidUrl, 'sha256': sha, 'size': size},
      'windows': {
        'url': 'https://example.com/DoomVpn-0.6.0-windows-x64.zip',
        'sha256': _sha,
        'size': 2048,
      },
    },
  });
}

void main() {
  group('SemVer', () {
    test('parses plain and build versions', () {
      expect(SemVer.tryParse('0.6.0'), const SemVer(0, 6, 0));
      expect(SemVer.tryParse('v1.2.3+7'), const SemVer(1, 2, 3, 7));
      expect(SemVer.tryParse(' 2.0.1 '), const SemVer(2, 0, 1));
    });

    test('rejects malformed and prerelease versions', () {
      for (final value in [
        '',
        '0.6',
        '0.6.0.1',
        '0.6.0-beta',
        '1.0.0+',
        'one.two.three',
      ]) {
        expect(SemVer.tryParse(value), isNull, reason: value);
      }
    });

    test('compares base version then build', () {
      expect(const SemVer(0, 6, 0).isNewerThan(const SemVer(0, 5, 9)), isTrue);
      expect(const SemVer(0, 6, 0, 7).isNewerThan(const SemVer(0, 6, 0, 6)), isTrue);
      expect(const SemVer(0, 6, 0, 6).isNewerThan(const SemVer(0, 6, 0, 6)), isFalse);
      expect(const SemVer(0, 5, 9).isNewerThan(const SemVer(0, 6, 0)), isFalse);
    });
  });

  group('UpdateManifest', () {
    test('parses a valid feed', () {
      final manifest = UpdateManifest.tryParse(_feed());
      expect(manifest, isNotNull);
      expect(manifest!.latest, const SemVer(0, 6, 0));
      expect(manifest.minimumSupported, const SemVer(0, 4, 0));
      expect(manifest.publishedAt, DateTime.utc(2026, 12, 11, 10));
      expect(manifest.notesFa, 'به‌روزرسانی فارسی');
      expect(manifest.notes(false), 'English notes');
      expect(manifest.notes(true), 'به‌روزرسانی فارسی');
      expect(manifest.forPlatform('android')!.size, 1024);
      expect(manifest.forPlatform('windows')!.size, 2048);
      expect(manifest.forPlatform('ios'), isNull);
    });

    test('drops untrusted platform entries but keeps the manifest', () {
      final manifest = UpdateManifest.tryParse(
        _feed(androidUrl: 'http://example.com/app.apk'),
      );
      expect(manifest, isNotNull);
      expect(manifest!.forPlatform('android'), isNull);
      expect(manifest.forPlatform('windows'), isNotNull);

      final badHash = UpdateManifest.tryParse(_feed(sha: 'not-a-sha'));
      expect(badHash!.forPlatform('android'), isNull);

      final huge = UpdateManifest.tryParse(
        _feed(size: UpdateManifest.maxAssetBytes + 1),
      );
      expect(huge!.forPlatform('android'), isNull);
    });

    test('rejects invalid latest and malformed JSON', () {
      expect(UpdateManifest.tryParse(_feed(latest: '0.6')), isNull);
      expect(UpdateManifest.tryParse('not json'), isNull);
      expect(UpdateManifest.tryParse('[]'), isNull);
      expect(UpdateManifest.tryParse(''), isNull);
    });

    test('falls back to the other language for notes', () {
      final decoded = jsonDecode(_feed()) as Map<String, dynamic>;
      decoded['notes_fa'] = '';
      final manifest = UpdateManifest.tryParse(jsonEncode(decoded));
      expect(manifest!.notes(true), 'English notes');
    });

    test('accepts per-ABI Android entries and ignores unknown keys', () {
      final decoded = jsonDecode(_feed()) as Map<String, dynamic>;
      decoded['platforms']['android_arm64'] = {
        'url': 'https://example.com/DoomVpn-0.6.0-arm64-v8a.apk',
        'sha256': _sha,
        'size': 512,
      };
      decoded['platforms']['ios'] = {
        'url': 'https://example.com/app.ipa',
        'sha256': _sha,
        'size': 1,
      };
      final manifest = UpdateManifest.tryParse(jsonEncode(decoded))!;

      expect(manifest.forPlatform('android_arm64')!.size, 512);
      expect(manifest.forPlatform('ios'), isNull);
    });

    test('picks the ABI artifact and falls back to the universal build', () {
      final decoded = jsonDecode(_feed()) as Map<String, dynamic>;
      final universal = UpdateManifest.tryParse(jsonEncode(decoded))!;
      expect(androidAssetKey(universal, abi: Abi.androidArm64), 'android');
      expect(androidAssetKey(universal, abi: Abi.androidArm), 'android');

      decoded['platforms']['android_arm64'] = {
        'url': 'https://example.com/DoomVpn-0.6.0-arm64-v8a.apk',
        'sha256': _sha,
        'size': 512,
      };
      decoded['platforms']['android_armv7'] = {
        'url': 'https://example.com/DoomVpn-0.6.0-armeabi-v7a.apk',
        'sha256': _sha,
        'size': 256,
      };
      final split = UpdateManifest.tryParse(jsonEncode(decoded))!;

      expect(androidAssetKey(split, abi: Abi.androidArm64), 'android_arm64');
      expect(androidAssetKey(split, abi: Abi.androidArm), 'android_armv7');
      expect(androidAssetKey(split, abi: Abi.androidX64), 'android');
    });
  });

  group('UpdateService.download', () {
    late Directory temp;
    final payload = utf8.encode('verified update payload');

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('doomvpn-update-test-');
    });

    tearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    UpdateService serviceReturning(List<int> body) {
      return UpdateService(
        client: MockClient((request) async => http.Response.bytes(body, 200)),
        manifestUrl: 'https://example.com/app-update.json',
      );
    }

    PlatformRelease releaseFor(List<int> body, {String? sha, int? size}) {
      return PlatformRelease(
        url: Uri.parse('https://example.com/app.apk'),
        sha256: sha ?? sha256.convert(body).toString(),
        size: size ?? body.length,
      );
    }

    test('saves and verifies a correct download', () async {
      final progress = <int>[];
      final file = await serviceReturning(payload).download(
        release: releaseFor(payload),
        directory: temp,
        fileName: 'app.apk',
        cancelToken: CancelToken(),
        onProgress: (received, total) => progress.add(received),
      );
      expect(await file.readAsBytes(), payload);
      expect(progress, isNotEmpty);
      expect(progress.last, payload.length);
    });

    test('deletes the file when the checksum does not match', () async {
      final file = File(p.join(temp.path, 'app.apk'));
      final service = serviceReturning(payload);
      await expectLater(
        service.download(
          release: releaseFor(payload, sha: 'b' * 64),
          directory: temp,
          fileName: 'app.apk',
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'checksum_mismatch',
          ),
        ),
      );
      expect(await file.exists(), isFalse);
    });

    test('rejects a length that differs from the feed', () async {
      final service = serviceReturning(payload);
      await expectLater(
        service.download(
          release: releaseFor(payload, size: payload.length + 1),
          directory: temp,
          fileName: 'app.apk',
          cancelToken: CancelToken(),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'size_mismatch',
          ),
        ),
      );
    });

    test('honours cancellation', () async {
      final token = CancelToken()..cancel();
      await expectLater(
        serviceReturning(payload).download(
          release: releaseFor(payload),
          directory: temp,
          fileName: 'app.apk',
          cancelToken: token,
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'cancelled',
          ),
        ),
      );
    });

    test('verifies a cached file before trusting it', () async {
      final service = serviceReturning(payload);
      final file = File(p.join(temp.path, 'app.apk'));
      await file.writeAsBytes(payload);

      expect(await service.verifyFile(file, releaseFor(payload)), isTrue);
      expect(
        await service.verifyFile(file, releaseFor(payload, sha: 'b' * 64)),
        isFalse,
      );
      expect(
        await service.verifyFile(file, releaseFor(payload, size: payload.length + 1)),
        isFalse,
      );

      await file.delete();
      expect(await service.verifyFile(file, releaseFor(payload)), isFalse);
    });
  });

  group('UpdateController', () {
    final fixedNow = DateTime.utc(2026, 12, 12, 9, 30);
    final current = SemVer.tryParse(AppStrings.appVersion)!;
    final newer = SemVer(current.major, current.minor, current.patch + 1).base;

    UpdateController controllerWith(MockClient client) {
      return UpdateController(
        service: UpdateService(
          client: client,
          manifestUrl: 'https://example.com/app-update.json',
        ),
        clock: () => fixedNow,
      );
    }

    test('a failed silent check does not consume the throttle window', () async {
      var calls = 0;
      final controller = controllerWith(
        MockClient((request) async {
          calls++;
          if (calls == 1) return http.Response('nope', 500);
          return http.Response.bytes(utf8.encode(_feed(latest: newer)), 200);
        }),
      );

      await controller.check(silent: true);
      expect(controller.phase, UpdatePhase.idle);
      expect(controller.lastCheckedAt, isNull);

      // The next due check runs immediately instead of waiting six hours.
      await controller.autoCheckIfDue();
      expect(calls, 2);
      expect(controller.lastCheckedAt, fixedNow);
      expect(controller.phase, UpdatePhase.available);
    });

    test('a failed manual check is recorded and shown', () async {
      final controller = controllerWith(
        MockClient((request) async => http.Response('nope', 500)),
      );

      await controller.check();
      expect(controller.phase, UpdatePhase.error);
      expect(controller.errorCode, 'http_status');
      expect(controller.lastCheckedAt, fixedNow);
    });

    test('a newer feed without a platform asset is reported', () async {
      final decoded = jsonDecode(_feed(latest: newer)) as Map<String, dynamic>;
      (decoded['platforms'] as Map<String, dynamic>).remove('windows');
      var calls = 0;
      final controller = controllerWith(
        MockClient((request) async {
          calls++;
          return http.Response.bytes(utf8.encode(jsonEncode(decoded)), 200);
        }),
      );

      await controller.check(silent: true);
      expect(controller.phase, UpdatePhase.error);
      expect(controller.errorCode, 'missing_asset');
      expect(controller.lastCheckedAt, isNull);
      expect(controller.updateAvailable, isFalse);

      // Not throttled: a publishing gap is retried on the next check.
      await controller.autoCheckIfDue();
      expect(calls, 2);
    });
  });

  group('UpdateService.fetchManifest', () {
    test('parses a valid response', () async {
      final service = UpdateService(
        client: MockClient(
          (request) async => http.Response.bytes(
            utf8.encode(_feed()),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
        manifestUrl: 'https://example.com/app-update.json',
      );
      final manifest = await service.fetchManifest();
      expect(manifest.latest, const SemVer(0, 6, 0));
    });

    test('rejects a bad status and an invalid body', () async {
      final badStatus = UpdateService(
        client: MockClient((request) async => http.Response('nope', 500)),
        manifestUrl: 'https://example.com/app-update.json',
      );
      await expectLater(
        badStatus.fetchManifest(),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'http_status',
          ),
        ),
      );

      final badBody = UpdateService(
        client: MockClient((request) async => http.Response('not json', 200)),
        manifestUrl: 'https://example.com/app-update.json',
      );
      await expectLater(
        badBody.fetchManifest(),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'invalid_manifest',
          ),
        ),
      );
    });

    test('refuses an insecure feed URL', () async {
      final service = UpdateService(
        client: MockClient((request) async => http.Response(_feed(), 200)),
        manifestUrl: 'http://example.com/app-update.json',
      );
      await expectLater(
        service.fetchManifest(),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.code,
            'code',
            'invalid_url',
          ),
        ),
      );
    });
  });

  group('WindowsUpdater', () {
    test('builds a script that waits, copies, relaunches and cleans up', () {
      final script = WindowsUpdater.buildScript(
        appPid: 4242,
        source: r"C:\Temp\doom update",
        target: r"C:\Apps\DOOM VPN",
        exeName: WindowsUpdater.executableName,
        relaunch: true,
        waitSeconds: 45,
        logPath: r"C:\Temp\doom update.log",
      );
      expect(script, contains('pid=4242'));
      expect(script, contains(r"$source = 'C:\Temp\doom update'"));
      expect(script, contains(r"$target = 'C:\Apps\DOOM VPN'"));
      expect(script, contains('AddSeconds(45)'));
      expect(script, contains('Copy-Item'));
      expect(script, contains('DoomVpn.exe'));
      expect(script, contains(r'if ($true)'));
      expect(script, contains('Remove-Item'));
      expect(script, contains(r'$copied'));
    });

    test('escapes apostrophes in paths', () {
      final script = WindowsUpdater.buildScript(
        appPid: 1,
        source: r"C:\O'Brien\new",
        target: r"C:\O'Brien\old",
        exeName: 'DoomVpn.exe',
        relaunch: false,
        waitSeconds: 1,
        logPath: r"C:\O'Brien\log.txt",
      );
      expect(script, contains(r"'C:\O''Brien\new'"));
      expect(script, contains(r'if ($false)'));
    });

    test(
      'extracts an archive and writes the replacement script',
      () async {
        final base = await Directory.systemTemp.createTemp('doomvpn-prepare-');
        addTearDown(() async {
          if (await base.exists()) await base.delete(recursive: true);
        });
        final exeBytes = utf8.encode('fake exe');
        final archive = Archive()
          ..addFile(
            ArchiveFile.bytes(WindowsUpdater.executableName, exeBytes),
          );
        final zip = File(p.join(base.path, 'update.zip'));
        await zip.writeAsBytes(ZipEncoder().encode(archive));
        final install = Directory(p.join(base.path, 'install'));
        await install.create();

        final plan = await WindowsUpdater.prepare(
          zip: zip,
          version: const SemVer(0, 6, 0),
          installDir: install,
          appPid: 99,
          workDir: Directory(p.join(base.path, 'work')),
          relaunch: false,
          waitSeconds: 1,
        );

        expect(
          await File(p.join(plan.source.path, 'DoomVpn.exe')).readAsBytes(),
          exeBytes,
        );
        expect(await plan.script.exists(), isTrue);
        final scriptBytes = await plan.script.readAsBytes();
        expect(scriptBytes.take(3), [0xEF, 0xBB, 0xBF]);
        final script = utf8.decode(scriptBytes.skip(3).toList());
        expect(script, contains('pid=99'));
      },
      skip: Platform.isWindows ? false : 'Windows-only updater',
    );

    test(
      'the generated PowerShell script replaces files and self-deletes',
      () async {
        final base = await Directory.systemTemp.createTemp('doomvpn-script-');
        addTearDown(() async {
          if (await base.exists()) await base.delete(recursive: true);
        });
        final source = Directory(p.join(base.path, 'source'));
        final target = Directory(p.join(base.path, 'target'));
        await source.create();
        await target.create();
        await File(p.join(target.path, 'DoomVpn.exe')).writeAsString('OLD');
        await File(p.join(source.path, 'DoomVpn.exe')).writeAsString('NEW');
        await Directory(p.join(source.path, 'data')).create();
        await File(
          p.join(source.path, 'data', 'payload.txt'),
        ).writeAsString('payload');
        final log = File(p.join(base.path, 'updater.log'));
        final script = File(p.join(base.path, 'updater.ps1'));
        await script.writeAsString(
          '\uFEFF${WindowsUpdater.buildScript(
            appPid: 999999,
            source: source.path,
            target: target.path,
            exeName: WindowsUpdater.executableName,
            relaunch: false,
            waitSeconds: 1,
            logPath: log.path,
          )}',
        );

        final result = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          script.path,
        ]);

        final reason = log.existsSync()
            ? '${result.exitCode}\n${result.stdout}\n${result.stderr}\n${log.readAsStringSync()}'
            : '${result.exitCode}\n${result.stdout}\n${result.stderr}\nno log written';
        expect(result.exitCode, 0, reason: reason);
        expect(await File(p.join(target.path, 'DoomVpn.exe')).readAsString(), 'NEW');
        expect(
          await File(p.join(target.path, 'data', 'payload.txt')).readAsString(),
          'payload',
        );
        expect(await script.exists(), isFalse);
      },
      skip: Platform.isWindows ? false : 'Windows-only updater',
    );
  });

  group('committed feed', () {
    test('dist/app-update.json parses and every entry is trusted', () async {
      final feed = File(p.join('..', 'dist', 'app-update.json'));
      expect(await feed.exists(), isTrue);
      final manifest = UpdateManifest.tryParse(await feed.readAsString());
      expect(manifest, isNotNull);

      // A feed may publish a universal Android build, per-ABI splits, or both.
      final androidKeys = [
        'android',
        'android_arm64',
        'android_armv7',
        'android_x64',
      ].where((key) => manifest!.forPlatform(key) != null).toList();
      expect(androidKeys, isNotEmpty, reason: 'no Android artifact in the feed');

      for (final platform in [...androidKeys, 'windows']) {
        final release = manifest!.forPlatform(platform);
        expect(release, isNotNull, reason: platform);
        expect(release!.isTrusted, isTrue, reason: platform);
        expect(release.size, lessThanOrEqualTo(UpdateManifest.maxAssetBytes));
      }
    });
  });
}
