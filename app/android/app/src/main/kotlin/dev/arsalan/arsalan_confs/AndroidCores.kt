package dev.arsalan.arsalan_confs

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.system.Os
import android.system.OsConstants
import androidx.localbroadcastmanager.content.LocalBroadcastManager
import io.flutter.plugin.common.MethodChannel
import org.torproject.jni.TorService
import java.io.File
import java.io.FileNotFoundException

internal class AndroidCores(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private var torResult: MethodChannel.Result? = null
    private var torConnection: ServiceConnection? = null
    private var torService: TorService? = null
    private var circuitReady = false

    private val statuses = LocalBroadcastManager.getInstance(context)
    private val torStatus = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when {
                intent.action == TorService.ACTION_ERROR -> stopTor("Tor could not start.")
                intent.getStringExtra(TorService.EXTRA_STATUS) == TorService.STATUS_ON -> {
                    circuitReady = true
                    completeTorStart()
                }
            }
        }
    }

    private val torDeadline = Runnable { stopTor("Tor bootstrap timed out.") }

    fun install(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "packageName" -> result.success(context.packageName)
                    "xrayPath" -> result.success(
                        nativeLibrary("libdoom_xray.so").takeIf { it.canExecute() }?.absolutePath
                    )
                    "xray" -> result.success(xray())
                    "startTor" -> startTor(result)
                    "stopTor" -> {
                        stopTor()
                        result.success(null)
                    }
                    "psiphonAvailable" -> result.success(psiphonAvailable())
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

    private fun psiphonAvailable(): Boolean {
        // The pinned upstream library uses 4 KiB ELF segment alignment.
        if (Os.sysconf(OsConstants._SC_PAGESIZE) != 4096L) return false
        if (!nativeLibrary("libpsiphontunnel.so").isFile) return false
        return try {
            context.assets.open("doom-cores/psiphon/config.json").use { true }
        } catch (_: FileNotFoundException) {
            false
        }
    }

    private fun psiphon(): Map<String, String>? {
        if (!psiphonAvailable()) return null
        val config = context.assets.open("doom-cores/psiphon/config.json").bufferedReader().use { it.readText() }
        val entries = try {
            context.assets.open("doom-cores/psiphon/entries.txt").bufferedReader().use { it.readText() }
        } catch (_: FileNotFoundException) {
            ""
        }
        return mapOf(
            "library" to nativeLibrary("libpsiphontunnel.so").absolutePath,
            "config" to config,
            "entries" to entries,
            "data" to context.getDir("psiphon", Context.MODE_PRIVATE).absolutePath,
        )
    }

    private fun startTor(result: MethodChannel.Result) {
        if (torConnection != null) {
            result.error("core_busy", "Tor is already running.", null)
            return
        }
        TorService.getTorrc(context).writeText("SocksPort auto\nHTTPTunnelPort 0\n")
        torResult = result
        circuitReady = false
        statuses.registerReceiver(torStatus, IntentFilter(TorService.ACTION_STATUS).apply {
            addAction(TorService.ACTION_ERROR)
        })
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (torConnection !== this) return
                torService = (binder as TorService.LocalBinder).service
                completeTorStart()
            }

            override fun onServiceDisconnected(name: ComponentName) {
                if (torConnection === this) stopTor("Tor stopped.")
            }

            override fun onBindingDied(name: ComponentName) {
                if (torConnection === this) stopTor("Tor binding ended.")
            }
        }
        torConnection = connection
        try {
            if (context.bindService(Intent(context, TorService::class.java), connection, Context.BIND_AUTO_CREATE)) {
                handler.postDelayed(torDeadline, 55_000)
            } else {
                stopTor("Could not bind the Tor service.")
            }
        } catch (_: Exception) {
            stopTor("Could not bind the Tor service.")
        }
    }

    private fun completeTorStart() {
        val result = torResult ?: return
        if (!circuitReady) return
        val port = torService?.socksPort ?: 0
        if (port !in 1..65535) {
            handler.postDelayed({ if (torResult === result) completeTorStart() }, 100)
            return
        }
        handler.removeCallbacks(torDeadline)
        torResult = null
        result.success(port)
    }

    fun stopTor(reason: String = "Tor startup cancelled.") {
        handler.removeCallbacks(torDeadline)
        torResult?.error("core_unavailable", reason, null)
        torResult = null
        val connection = torConnection ?: return
        torConnection = null
        torService = null
        circuitReady = false
        statuses.unregisterReceiver(torStatus)
        runCatching { context.unbindService(connection) }
    }
}
