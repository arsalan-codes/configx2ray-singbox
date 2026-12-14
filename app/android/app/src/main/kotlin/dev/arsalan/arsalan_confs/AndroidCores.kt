package dev.arsalan.arsalan_confs

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Message
import android.os.Messenger
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException

internal class AndroidCores(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private var torResult: MethodChannel.Result? = null
    private var torConnection: ServiceConnection? = null
    private lateinit var events: MethodChannel
    private val torDeadline = Runnable { stopTor("Tor bootstrap timed out.") }

    fun install(channel: MethodChannel) {
        events = channel
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "vpnMode" -> {
                        com.clashsing.flutter_sing_box.utils.SettingsManager.serviceMode = "vpn"
                        result.success(null)
                    }
                    "packageName" -> result.success(context.packageName)
                    "xrayPath" -> result.success(
                        nativeLibrary("libdoom_xray.so").takeIf { it.canExecute() }?.absolutePath
                    )
                    "aetherPath" -> result.success(
                        nativeLibrary("libdoom_aether.so").takeIf { it.canExecute() }?.absolutePath
                    )
                    "xray" -> Thread {
                        val paths = runCatching { xray() }.getOrNull()
                        handler.post { result.success(paths) }
                    }.start()
                    "startTor" -> startTor(result, call.argument<String>("mode") ?: "direct",
                        call.argument<List<String>>("lines") ?: emptyList())
                    "stopTor" -> {
                        stopTor()
                        result.success(null)
                    }
                    "psiphonSupported" -> result.success(psiphonSupported())
                    "psiphon" -> result.success(psiphon())
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("core_unavailable", "Could not prepare the Android core.", null)
            }
        }
    }

    private fun nativeLibrary(name: String) = File(context.applicationInfo.nativeLibraryDir, name)

    private fun xray(): Map<String, String>? {
        val binary = nativeLibrary("libdoom_xray.so")
        if (!binary.canExecute()) return null
        val assets = context.getDir("xray-assets-v26.11.9", Context.MODE_PRIVATE)
        for (name in listOf("geoip.dat", "geosite.dat")) {
            val file = File(assets, name)
            if (!file.isFile || file.length() == 0L) {
                val temp = File(assets, "$name.tmp")
                context.assets.open("doom-cores/xray/$name").use { input ->
                    temp.outputStream().use { output -> input.copyTo(output) }
                }
                check(temp.renameTo(file))
            }
        }
        return mapOf("executable" to binary.absolutePath, "assets" to assets.absolutePath)
    }

    private fun psiphonSupported(): Boolean {
        // The pinned upstream library uses 4 KiB ELF segment alignment.
        if (Os.sysconf(OsConstants._SC_PAGESIZE) != 4096L) return false
        return nativeLibrary("libpsiphontunnel.so").isFile
    }

    private fun psiphon(): Map<String, String>? {
        if (!psiphonSupported()) return null
        val config = try {
            context.assets.open("doom-cores/psiphon/config.json").bufferedReader().use { it.readText() }
        } catch (_: FileNotFoundException) {
            ""
        }
        val entries = try {
            context.assets.open("doom-cores/psiphon/entries.txt").bufferedReader().use { it.readText() }
        } catch (_: FileNotFoundException) {
            ""
        }
        return mapOf(
            "library" to nativeLibrary("libpsiphontunnel.so").absolutePath,
            "config" to config,
            "entries" to entries,
            "data" to File(context.noBackupFilesDir, "psiphon").apply { mkdirs() }.absolutePath,
        )
    }

    private fun startTor(result: MethodChannel.Result, mode: String, lines: List<String>) {
        if (torConnection != null) {
            result.error("core_busy", "Tor is already running.", null)
            return
        }
        val supported = setOf("obfs2", "obfs3", "obfs4", "snowflake",
            "webtunnel", "meek_lite", "scramblesuit")
        require(mode in supported || mode in setOf("direct", "vanilla", "mixed"))
        val plugins = lines.map { it.substringBefore(' ') }.filter { it in supported }.distinct()
        require(mode == "mixed" || plugins == if (mode in supported) listOf(mode) else emptyList<String>())
        require((mode == "direct") == lines.isEmpty() && lines.size <= 32)
        val options = buildString {
            if (lines.isNotEmpty()) appendLine("UseBridges 1")
            if (plugins.isNotEmpty()) {
                val helper = nativeLibrary("libdoom_pt.so")
                require(helper.canExecute())
                appendLine("ClientTransportPlugin ${plugins.joinToString(",")} exec ${helper.absolutePath}")
            }
            lines.forEach { line ->
                require(line.all { it in ' '..'~' && it != '\\' && it != '#' })
                appendLine("Bridge $line")
            }
        }
        File(context.noBackupFilesDir, "tor-bridges.conf").writeText(options)
        torResult = result
        val connection = object : ServiceConnection {
            private fun fail() {
                if (torConnection !== this) return
                val wasRunning = torResult == null
                stopTor("Tor worker stopped.")
                if (wasRunning) events.invokeMethod("torStopped", null)
            }

            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (torConnection !== this) return
                val reply = Messenger(Handler(Looper.getMainLooper()) { message ->
                    if (torConnection === this) {
                        if (message.what == 2) {
                            if (torResult != null) events.invokeMethod("torProgress", message.arg1)
                            return@Handler true
                        }
                        val port = message.arg1
                        if (port !in 1..65535) {
                            fail()
                        } else {
                            handler.removeCallbacks(torDeadline)
                            val pending = torResult
                            torResult = null
                            pending?.success(port)
                        }
                    }
                    true
                })
                runCatching {
                    val request = Message.obtain(null, 1).apply { replyTo = reply }
                    Messenger(binder).send(request)
                }.onFailure { fail() }
            }

            override fun onServiceDisconnected(name: ComponentName) = fail()
            override fun onBindingDied(name: ComponentName) = fail()
            override fun onNullBinding(name: ComponentName) = fail()
        }
        torConnection = connection
        try {
            if (context.bindService(Intent(context, TorWorkerService::class.java), connection, Context.BIND_AUTO_CREATE)) {
                handler.postDelayed(torDeadline, 150_000)
            } else {
                stopTor("Could not bind the Tor service.")
            }
        } catch (_: Exception) {
            stopTor("Could not bind the Tor service.")
        }
    }

    fun stopTor(reason: String = "Tor startup cancelled.") {
        handler.removeCallbacks(torDeadline)
        torResult?.error("core_unavailable", reason, null)
        torResult = null
        val connection = torConnection ?: return
        torConnection = null
        runCatching { context.unbindService(connection) }
    }
}
