package com.varinghub.nexasisni

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock

/** Protects user-started local work through app switches and screen lock. */
class GenerationService : Service() {
    companion object {
        const val CANCEL = "com.varinghub.nexasisni.CANCEL_GENERATION"
        private const val CHANNEL = "local_generation"
        private const val NOTIFICATION = 7301
        var current: GenerationService? = null
            private set
    }
    internal var backend: GenerationBackend = ChatRuntime
    internal val isCpuAwake: Boolean get() = lease?.isHeld == true
    private val handler = Handler(Looper.getMainLooper())
    private var lease: PowerManager.WakeLock? = null
    private var requestId: String? = null
    private var lastUpdate = 0L
    private val renew = object : Runnable {
        override fun run() {
            if (requestId == null) return
            lease?.let { if (it.isHeld) it.release(); it.acquire(10 * 60 * 1000L) }
            handler.postDelayed(this, 9 * 60 * 1000L)
        }
    }
    override fun onCreate() {
        super.onCreate()
        current = this
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Local AI generation", NotificationManager.IMPORTANCE_LOW)
                .apply { description = "Progress and Cancel for your on-device AI request" }
        )
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("requestId")
        if (intent?.action == CANCEL) {
            if (id != null) backend.cancel(id)
            // Stale Cancel actions must never stop a newer request.
            if (backend.activeRequest == null) stopSelf()
            return START_NOT_STICKY
        }
        if (id == null || backend.activeRequest != id) {
            if (requestId == null) stopSelf()
            return START_NOT_STICKY
        }
        requestId = id
        try {
            val notification = notification(id, "Preparing your request…")
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            else startForeground(NOTIFICATION, notification)
            lease = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:local-generation")
                .apply { setReferenceCounted(false); acquire(10 * 60 * 1000L) }
            handler.postDelayed(renew, 9 * 60 * 1000L)
            backend.started(id)
        } catch (error: Exception) {
            backend.failedStart(id, error.message ?: "Android could not start background generation.")
            finish(id)
        }
        return START_NOT_STICKY
    }
    private fun notification(id: String, text: String): Notification {
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val cancel = PendingIntent.getService(this, id.hashCode(),
            Intent(this, GenerationService::class.java).setAction(CANCEL).setData(Uri.parse("nexasis://generation/$id")).putExtra("requestId", id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Nexasis-ni-AI · Generating")
            .setContentText(text).setContentIntent(open)
            .setOnlyAlertOnce(true).setOngoing(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
            .build()
    }
    fun progress(id: String, tokens: Int, phase: String) {
        if (requestId != id || SystemClock.elapsedRealtime() - lastUpdate < 1000) return
        lastUpdate = SystemClock.elapsedRealtime()
        val text = if (phase == "prompt") "Reading prompt…" else "Generating · $tokens tokens · tap to open"
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification(id, text))
    }
    fun finish(id: String) {
        if (requestId != id) return
        requestId = null
        handler.removeCallbacks(renew)
        lease?.let { if (it.isHeld) it.release() }
        lease = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }
    override fun onDestroy() {
        val interrupted = requestId
        requestId = null
        handler.removeCallbacksAndMessages(null)
        lease?.let { if (it.isHeld) it.release() }
        lease = null
        if (current === this) current = null
        if (interrupted != null) backend.cancel(interrupted)
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
