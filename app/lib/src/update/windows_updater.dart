import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'semver.dart';
import 'update_service.dart';

/// Prepared Windows update: extracted files plus the script that replaces the
/// running installation after the current process exits.
class WindowsUpdatePlan {
  const WindowsUpdatePlan({
    required this.script,
    required this.source,
    required this.target,
    required this.log,
  });

  final File script;
  final Directory source;
  final Directory target;
  final File log;
}

class WindowsUpdater {
  static const executableName = 'DoomVpn.exe';

  /// Extracts [zip] into a work directory and writes the updater script.
  ///
  /// Set [relaunch] and [waitSeconds] only from tests; production always waits
  /// for the app to exit and restarts the new executable.
  static Future<WindowsUpdatePlan> prepare({
    required File zip,
    required SemVer version,
    required Directory installDir,
    required int appPid,
    Directory? workDir,
    bool relaunch = true,
    int waitSeconds = 45,
  }) async {
    if (!Platform.isWindows) {
      throw const UpdateException('unsupported', 'Windows updates require Windows.');
    }

    final root = workDir ??
        Directory(
          p.join(
            (await getTemporaryDirectory()).path,
            'doomvpn-update-${version.base}',
          ),
        );
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
    await root.create(recursive: true);
    await extractFileToDisk(zip.path, root.path);

    final newExe = File(p.join(root.path, executableName));
    if (!await newExe.exists()) {
      throw const UpdateException(
        'invalid_archive',
        'The update archive does not contain $executableName.',
      );
    }

    final script = File(
      p.join(root.parent.path, 'doomvpn-updater-$appPid.ps1'),
    );
    final log = File(p.join(root.parent.path, 'doomvpn-update.log'));
    final content = buildScript(
      appPid: appPid,
      source: root.path,
      target: installDir.path,
      exeName: executableName,
      relaunch: relaunch,
      waitSeconds: waitSeconds,
      logPath: log.path,
    );
    // Windows PowerShell needs a BOM to read non-ASCII paths correctly.
    await script.writeAsString('\uFEFF$content');

    return WindowsUpdatePlan(
      script: script,
      source: root,
      target: installDir,
      log: log,
    );
  }

  /// Starts the replacement script detached from this process.
  static Future<void> launch(WindowsUpdatePlan plan) async {
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        plan.script.path,
      ],
      mode: ProcessStartMode.detached,
    );
  }

  /// The installation directory must be writable to replace the executable.
  static Future<bool> canWrite(Directory directory) async {
    try {
      final probe = File(p.join(directory.path, '.doomvpn-write-test'));
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Builds a PowerShell script that waits for [appPid], copies the extracted
  /// tree over [target], restarts the executable and cleans up.
  static String buildScript({
    required int appPid,
    required String source,
    required String target,
    required String exeName,
    required bool relaunch,
    required int waitSeconds,
    required String logPath,
  }) {
    final sourceLiteral = _quote(source);
    final targetLiteral = _quote(target);
    final exeLiteral = _quote(p.join(target, exeName));
    final logLiteral = _quote(logPath);
    final relaunchValue = relaunch ? r'$true' : r'$false';
    return '''
\$ErrorActionPreference = 'Stop'
\$log = $logLiteral
function Write-Log([string]\$message) {
  try { Add-Content -LiteralPath \$log -Value ("{0} {1}" -f (Get-Date -Format o), \$message) } catch { }
}
try {
  Write-Log "updater start pid=$appPid"
  \$deadline = (Get-Date).AddSeconds($waitSeconds)
  while ((Get-Process -Id $appPid -ErrorAction SilentlyContinue) -and ((Get-Date) -lt \$deadline)) {
    Start-Sleep -Milliseconds 300
  }
  Start-Sleep -Milliseconds 700
  \$source = $sourceLiteral
  \$target = $targetLiteral
  \$copied = \$false
  for (\$attempt = 0; \$attempt -lt 40; \$attempt++) {
    try {
      Copy-Item -Path (Join-Path \$source '*') -Destination \$target -Recurse -Force -ErrorAction Stop
      Write-Log "copy complete on attempt \$attempt"
      \$copied = \$true
      break
    } catch {
      Write-Log "copy retry \${attempt}: \$_"
      Start-Sleep -Milliseconds 700
    }
  }
  if (-not \$copied) { throw 'could not replace the installed files' }
  \$exe = $exeLiteral
  if (-not (Test-Path -LiteralPath \$exe)) { throw "new executable missing: \$exe" }
  Write-Log 'update installed'
  if ($relaunchValue) {
    Start-Process -FilePath \$exe -WorkingDirectory \$target | Out-Null
    Write-Log 'relaunched'
  }
  Remove-Item -LiteralPath \$source -Recurse -Force -ErrorAction SilentlyContinue
  Write-Log 'done'
} catch {
  Write-Log "failed: \$_"
  exit 1
} finally {
  Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
}
''';
  }

  static String _quote(String value) => "'${value.replaceAll("'", "''")}'";
}
