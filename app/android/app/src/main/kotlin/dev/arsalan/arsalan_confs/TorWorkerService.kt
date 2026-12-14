package dev.arsalan.arsalan_confs

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import androidx.localbroadcastmanager.content.LocalBroadcastManager
import org.torproject.jni.TorService
import java.util.concurrent.Executors

// Never load libtor in the Flutter process. Only the SOCKS port crosses IPC.
class TorWorkerService : TorService() {
    private val handler = Handler(Looper.getMainLooper())
    private var client: Messenger? = null
    private var ready = false
    private var failed = false
    private var destroyed = false
    private var progress = -1
    private val control = Executors.newSingleThreadExecutor()
    private val percent = Regex("""\bPROGRESS=(\d{1,3})\b""")
    private val poll = Runnable { checkBootstrap() }

    // STATUS_ON can already have been delivered before the binding completes.
    // Read the control socket off the UI thread, one request at a time.
    private fun checkBootstrap() {
        if (destroyed || failed || client == null) return
        control.execute {
            val state = runCatching { getInfo("status/bootstrap-phase") }.getOrNull()
            val value = state?.let { percent.find(it)?.groupValues?.get(1)?.toIntOrNull() }
            val circuit = runCatching { getInfo("status/circuit-established") }.getOrNull()
            handler.post {
                if (destroyed || failed || client == null) return@post
                if (value != null && value in 0..100 && progress != value) {
                    progress = value
                    runCatching { client?.send(Message.obtain(null, 2, value, 0)) }
                }
                if (circuit == "1") ready = true
                report()
            }
        }
    }
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { message ->
        client = message.replyTo
        report()
        true
    })
    private val status = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when {
                intent.action == ACTION_ERROR -> failed = true
                // STATUS_ON only means the daemon is up; the control port still
                // has to report a built circuit before a port may be handed out.
                intent.getStringExtra(EXTRA_STATUS) == STATUS_ON -> Unit
                intent.getStringExtra(EXTRA_STATUS) in listOf(STATUS_OFF, STATUS_STOPPING) -> failed = true
            }
            report()
        }
    }

    override fun onCreate() {
        val options = java.io.File(noBackupFilesDir, "tor-bridges.conf")
        getTorrc(this).writeText("SocksPort auto\nHTTPTunnelPort 0\n" +
            if (options.isFile) options.readText() else "")
        LocalBroadcastManager.getInstance(this).registerReceiver(status, IntentFilter(ACTION_STATUS).apply {
            addAction(ACTION_ERROR)
        })
        super.onCreate()
    }

    override fun onBind(intent: Intent): IBinder = endpoint.binder

    private fun report() {
        handler.removeCallbacks(poll)
        val recipient = client ?: return
        if (!failed && !ready) {
            handler.postDelayed(poll, 1000)
            return
        }
        val port = if (failed) 0 else getSocksPort()
        if (!failed && port !in 1..65535) {
            handler.postDelayed(poll, 100)
            return
        }
        runCatching { recipient.send(Message.obtain(null, 1, port, 0)) }
    }

    override fun onDestroy() {
        destroyed = true
        control.shutdownNow()
        client = null
        handler.removeCallbacks(poll)
        LocalBroadcastManager.getInstance(this).unregisterReceiver(status)
        super.onDestroy()
    }
}
