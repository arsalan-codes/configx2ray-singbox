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

// Never load libtor in the Flutter process. Only the SOCKS port crosses IPC.
class TorWorkerService : TorService() {
    private val handler = Handler(Looper.getMainLooper())
    private var client: Messenger? = null
    private var ready = false
    private var failed = false
    private val poll = Runnable { report() }
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { message ->
        client = message.replyTo
        report()
        true
    })
    private val status = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when {
                intent.action == ACTION_ERROR -> failed = true
                intent.getStringExtra(EXTRA_STATUS) == STATUS_ON -> ready = true
                intent.getStringExtra(EXTRA_STATUS) == STATUS_OFF -> failed = true
            }
            report()
        }
    }

    override fun onCreate() {
        getTorrc(this).writeText("SocksPort auto\nHTTPTunnelPort 0\n")
        LocalBroadcastManager.getInstance(this).registerReceiver(status, IntentFilter(ACTION_STATUS).apply {
            addAction(ACTION_ERROR)
        })
        super.onCreate()
    }

    override fun onBind(intent: Intent): IBinder = endpoint.binder

    private fun report() {
        handler.removeCallbacks(poll)
        val recipient = client ?: return
        if (!failed && !ready) return
        val port = if (failed) 0 else getSocksPort()
        if (!failed && port !in 1..65535) {
            handler.postDelayed(poll, 100)
            return
        }
        runCatching { recipient.send(Message.obtain(null, 1, port, 0)) }
    }

    override fun onDestroy() {
        client = null
        handler.removeCallbacks(poll)
        LocalBroadcastManager.getInstance(this).unregisterReceiver(status)
        super.onDestroy()
    }
}
