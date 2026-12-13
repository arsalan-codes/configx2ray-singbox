package dev.arsalan.arsalan_confs

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "doomvpn/updater"

    private val cores by lazy { AndroidCores(applicationContext) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        cores.install(MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "doomvpn/cores"))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "compatible" -> {
                        val path = call.argument<String>("path")
                        Thread {
                            val valid = path != null && compatible(File(path))
                            runOnUiThread { result.success(valid) }
                        }.start()
                    }
                    "canInstall" -> result.success(canRequestPackageInstalls())
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        result.success(path != null && installApk(path))
                    }
                    "openInstallSettings" -> {
                        openInstallSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        cores.stopTor()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun canRequestPackageInstalls(): Boolean =
        packageManager.canRequestPackageInstalls()

    @Suppress("DEPRECATION")
    private fun compatible(file: File): Boolean = runCatching {
        require(file.isFile && file.canonicalFile.toPath().startsWith(cacheDir.canonicalFile.toPath()))
        val flags = android.content.pm.PackageManager.GET_SIGNATURES
        val current = packageManager.getPackageInfo(packageName, flags)
        val candidate = requireNotNull(packageManager.getPackageArchiveInfo(file.absolutePath, flags))
        val installed = requireNotNull(current.signatures).toSet()
        candidate.packageName == packageName && candidate.versionCode > current.versionCode &&
            installed.isNotEmpty() && installed == requireNotNull(candidate.signatures).toSet()
    }.getOrDefault(false)

    private fun installApk(path: String): Boolean {
        return try {
            val apk = File(path)
            // Only files inside the app cache may be handed to the installer.
            val cacheRoot = cacheDir.canonicalFile.toPath()
            if (!apk.exists() || !apk.canonicalFile.toPath().startsWith(cacheRoot)) {
                return false
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updater", apk)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openInstallSettings() {
        try {
            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                .setData(Uri.parse("package:$packageName"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (_: Exception) {
            // Some OEM builds hide this screen; the app shows manual guidance.
        }
    }
}
