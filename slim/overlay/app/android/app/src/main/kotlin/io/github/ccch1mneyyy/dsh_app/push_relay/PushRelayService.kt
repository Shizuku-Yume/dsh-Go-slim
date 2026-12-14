package io.github.ccch1mneyyy.dsh_app.push_relay

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.notify.ChatNotifier
import io.github.ccch1mneyyy.dsh_app.remote.RemoteBackgroundService
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.random.Random

internal class PushRelayService : Service() {
    private lateinit var store: PushRelayStore
    private val workers = ConcurrentHashMap<String, HostWorker>()
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate() {
        super.onCreate()
        store = PushRelayStore(applicationContext)
        ensureChannel(this)
        registerNetworkCallback()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            promoteForeground()
            isRunning = true
            activeInstance = this
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not promote push relay service to foreground", e)
            isRunning = false
            activeInstance = null
            stopSelf(startId)
            return START_NOT_STICKY
        }
        syncWorkers()
        if (workers.isEmpty()) {
            stopServiceCleanly()
            return START_NOT_STICKY
        }
        if (RemoteBackgroundService.yieldToPushRelay()) {
            setRemoteKeepAlive(applicationContext, true)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        activeInstance = null
        liveStatuses.clear()
        unregisterNetworkCallback()
        workers.values.forEach { it.stop() }
        workers.clear()
        super.onDestroy()
    }

    private fun promoteForeground() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification)
            return
        }
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
        } else {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_NONE
        }
        startForeground(NOTIFICATION_ID, notification, type)
    }

    private fun buildNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setContentTitle(if (remoteKeepAlive) "后台连接与推送通道" else "离线推送连接")
            .setContentText(if (remoteKeepAlive) "正在后台保持远程连接与离线推送通道" else "正在后台保持离线推送通道")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pending)
            .build()
    }

    private fun syncWorkers() {
        val enabled = store.getEnabled().associateBy { it.hostId }

        // Stop removed or disabled workers
        val toRemove = workers.keys.filter { it !in enabled.keys }
        for (hostId in toRemove) {
            workers.remove(hostId)?.stop()
            emitStatus(hostId, "off", "", 0L, 0L)
            liveStatuses.remove(hostId)
        }

        // Start or restart changed workers
        for ((hostId, cfg) in enabled) {
            val existing = workers[hostId]
            if (existing != null && existing.configSignature() == cfgSignature(cfg)) {
                liveStatuses[hostId]?.let { statusListener?.invoke(it) }
                continue
            }
            existing?.stop()
            val worker = HostWorker(cfg)
            workers[hostId] = worker
            worker.start()
        }
    }

    private fun cfgSignature(cfg: PushRelayHostConfig): String =
        "${cfg.hostName}|${cfg.subscribeUrl}|${cfg.token}"

    private fun stopServiceCleanly() {
        isRunning = false
        activeInstance = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun registerNetworkCallback() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        connectivityManager = cm
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                workers.values.forEach { it.reconnectNow() }
            }

            override fun onLost(network: Network) {
                workers.values.forEach { it.abortConnection() }
            }
        }
        networkCallback = cb
        runCatching { cm.registerDefaultNetworkCallback(cb) }
    }

    private fun unregisterNetworkCallback() {
        val cm = connectivityManager ?: return
        val cb = networkCallback ?: return
        runCatching { cm.unregisterNetworkCallback(cb) }
        networkCallback = null
    }

    private inner class HostWorker(private val cfg: PushRelayHostConfig) {
        private val running = AtomicBoolean(true)
        private val sleepLock = Object()
        @Volatile
        private var currentConn: HttpURLConnection? = null
        @Volatile
        private var resetBackoff = false
        private var thread: Thread? = null

        fun configSignature(): String = cfgSignature(cfg)

        fun start() {
            thread = Thread({ runLoop() }, "dsh-push-${cfg.hostId}").apply {
                isDaemon = true
                start()
            }
        }

        fun stop() {
            running.set(false)
            abortConnection()
            synchronized(sleepLock) { sleepLock.notifyAll() }
        }

        fun reconnectNow() {
            resetBackoff = true
            abortConnection()
            synchronized(sleepLock) { sleepLock.notifyAll() }
        }

        fun abortConnection() {
            runCatching { currentConn?.disconnect() }
        }

        private fun runLoop() {
            var backoffIdx = 0
            while (running.get()) {
                if (resetBackoff) {
                    backoffIdx = 0
                    resetBackoff = false
                }
                emitStatus(cfg.hostId, "connecting", "", cfg.lastEventAt, cfg.lastConnectedAt)
                val outcome = connectAndRead()
                if (!running.get()) break

                if (outcome == Outcome.AUTH_ERROR) {
                    store.updateStatus(cfg.hostId, lastError = "鉴权失败（Token 不匹配）")
                    emitStatus(
                        cfg.hostId,
                        "auth_error",
                        "鉴权失败（Token 不匹配）",
                        store.get(cfg.hostId)?.lastEventAt ?: 0L,
                        store.get(cfg.hostId)?.lastConnectedAt ?: 0L,
                    )
                    // Pause frequent retries on 401/403 until config or network changes
                    waitWithInterrupt(300_000L)
                    continue
                }

                if (outcome == Outcome.CONNECTED_THEN_LOST) {
                    backoffIdx = 0
                }
                val baseMs = BACKOFF_MS[backoffIdx.coerceAtMost(BACKOFF_MS.lastIndex)]
                if (backoffIdx < BACKOFF_MS.lastIndex) backoffIdx++
                val jitterMs = (baseMs * Random.nextDouble(0.0, 0.2)).toLong()
                val delayMs = baseMs + jitterMs
                emitStatus(
                    cfg.hostId,
                    "reconnecting",
                    "等待重连 (${delayMs / 1000}s)",
                    store.get(cfg.hostId)?.lastEventAt ?: 0L,
                    store.get(cfg.hostId)?.lastConnectedAt ?: 0L,
                )
                waitWithInterrupt(delayMs)
            }
        }

        private fun waitWithInterrupt(ms: Long) {
            synchronized(sleepLock) {
                if (!running.get() || resetBackoff) return
                runCatching { sleepLock.wait(ms) }
            }
        }

        private fun connectAndRead(): Outcome {
            var conn: HttpURLConnection? = null
            var connected = false
            try {
                val url = URL(cfg.subscribeUrl)
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 15_000
                    readTimeout = 65_000
                    useCaches = false
                    setRequestProperty("Authorization", "Bearer ${cfg.token}")
                    setRequestProperty("Accept", "text/event-stream")
                    val lastId = store.get(cfg.hostId)?.lastEventId ?: cfg.lastEventId
                    if (lastId.isNotBlank()) {
                        setRequestProperty("Last-Event-ID", lastId)
                    }
                }
                currentConn = conn
                val code = conn.responseCode
                if (code == 401 || code == 403) {
                    return Outcome.AUTH_ERROR
                }
                if (code !in 200..299) {
                    store.updateStatus(cfg.hostId, lastError = "HTTP $code")
                    return Outcome.ERROR
                }

                connected = true
                val now = System.currentTimeMillis()
                store.updateStatus(cfg.hostId, lastConnectedAt = now, lastError = "")
                emitStatus(
                    cfg.hostId,
                    "connected",
                    "",
                    store.get(cfg.hostId)?.lastEventAt ?: 0L,
                    now,
                )

                BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8)).use { reader ->
                    var eventName = ""
                    var eventId = ""
                    val dataBuf = StringBuilder()

                    while (running.get()) {
                        val line = reader.readLine() ?: break
                        if (line.isEmpty()) {
                            if (dataBuf.isNotEmpty()) {
                                val data = dataBuf.toString().trimEnd('\n')
                                if (eventName == "push" || eventName.isEmpty()) {
                                    handlePushEvent(eventId, data)
                                }
                            }
                            eventName = ""
                            eventId = ""
                            dataBuf.setLength(0)
                            continue
                        }
                        if (line.startsWith(":")) {
                            // Heartbeat comment (: ping)
                            continue
                        }
                        val colon = line.indexOf(':')
                        val field = if (colon >= 0) line.substring(0, colon) else line
                        val value = if (colon >= 0) line.substring(colon + 1).removePrefix(" ") else ""
                        when (field) {
                            "event" -> eventName = value
                            "id" -> eventId = value
                            "data" -> {
                                if (dataBuf.isNotEmpty()) dataBuf.append('\n')
                                dataBuf.append(value)
                            }
                        }
                    }
                }
                return Outcome.CONNECTED_THEN_LOST
            } catch (e: Exception) {
                if (running.get()) {
                    store.updateStatus(cfg.hostId, lastError = e.message ?: e.javaClass.simpleName)
                }
                return if (connected) Outcome.CONNECTED_THEN_LOST else Outcome.ERROR
            } finally {
                currentConn = null
                runCatching { conn?.disconnect() }
            }
        }

        private fun handlePushEvent(sseId: String, data: String) {
            val obj = runCatching { JSONObject(data) }.getOrNull() ?: return
            val id = obj.optString("id", sseId).ifBlank { sseId }
            val sessionId = obj.optString("sessionId", "")
            val now = System.currentTimeMillis()
            if (id.isNotBlank()) {
                store.updateStatus(cfg.hostId, lastEventId = id, lastEventAt = now)
            } else {
                store.updateStatus(cfg.hostId, lastEventAt = now)
            }
            emitStatus(
                cfg.hostId,
                "connected",
                "",
                now,
                store.get(cfg.hostId)?.lastConnectedAt ?: now,
            )

            // Foreground reading guard: skip system notification if user is actively viewing this session
            if (isActivelyViewing(cfg.hostId, sessionId)) {
                return
            }

            val hostJson = JSONObject()
                .put("kind", "ssh")
                .put("id", cfg.hostId)
                .toString()
            val title = obj.optString("title", "").ifBlank { cfg.hostName }
            val body = obj.optString("body", "")
            val fullText = obj.optString("fullText", "").ifBlank { null }
            val kind = obj.optString("kind", "done")
            val mood = obj.optString("mood", "").ifBlank { null }
            val attention = obj.optBoolean("attention", false)

            val post = ChatNotifier.Post(
                group = "$hostJson|$sessionId",
                key = "push:$id",
                attention = attention,
                title = title,
                text = body,
                publicText = "收到一条新消息",
                sessionId = sessionId,
                host = hostJson,
                kind = kind,
                eventId = id.ifBlank { null },
                canApprove = false,
                fullText = fullText,
                mood = mood,
            )
            Handler(Looper.getMainLooper()).post {
                ChatNotifier(applicationContext).show(post)
            }
        }
    }

    private enum class Outcome {
        CONNECTED_THEN_LOST,
        AUTH_ERROR,
        ERROR,
    }

    companion object {
        private const val TAG = "PushRelayService"
        private const val NOTIFICATION_ID = 42071
        const val CHANNEL_ID = "dsh-push-relay"
        private val BACKOFF_MS = longArrayOf(1_000L, 2_000L, 5_000L, 15_000L, 30_000L, 60_000L)

        @Volatile
        private var activeHostId: String? = null
        @Volatile
        private var activeSessionId: String? = null
        @Volatile
        private var appForeground: Boolean = false

        @Volatile
        var statusListener: ((Map<String, Any>) -> Unit)? = null
        private val liveStatuses = ConcurrentHashMap<String, Map<String, Any>>()

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        private var remoteKeepAlive: Boolean = false

        @Volatile
        private var activeInstance: PushRelayService? = null

        fun snapshotStatuses(): List<Map<String, Any>> = liveStatuses.values.toList()

        fun statusFor(hostId: String): Map<String, Any>? = liveStatuses[hostId]

        fun setRemoteKeepAlive(context: Context, active: Boolean): Boolean {
            remoteKeepAlive = active
            val inst = activeInstance
            if (isRunning && inst != null) {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIFICATION_ID, inst.buildNotification())
                return true
            }
            return false
        }

        fun setActiveView(hostId: String?, sessionId: String?, foreground: Boolean) {
            activeHostId = hostId
            activeSessionId = sessionId
            appForeground = foreground
        }

        private fun isActivelyViewing(hostId: String, sessionId: String): Boolean {
            if (!appForeground) return false
            if (sessionId.isBlank()) return false
            return activeHostId == hostId && activeSessionId == sessionId
        }

        private fun emitStatus(
            hostId: String,
            state: String,
            detail: String,
            lastEventAt: Long,
            lastConnectedAt: Long,
        ) {
            val payload = mapOf(
                "hostId" to hostId,
                "state" to state,
                "detail" to detail,
                "lastEventAt" to lastEventAt,
                "lastConnectedAt" to lastConnectedAt,
            )
            liveStatuses[hostId] = payload
            statusListener?.invoke(payload)
        }

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "离线推送连接",
                NotificationManager.IMPORTANCE_MIN,
            ).apply {
                description = "保持 SSH 主机离线推送通道的常驻状态提示"
                setShowBadge(false)
                enableLights(false)
                enableVibration(false)
                setSound(null, null)
            }
            nm.createNotificationChannel(channel)
        }

        fun sync(context: Context) {
            val app = context.applicationContext
            val store = PushRelayStore(app)
            val intent = Intent(app, PushRelayService::class.java)
            if (store.hasEnabled()) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } else {
                app.stopService(intent)
            }
        }
    }
}
