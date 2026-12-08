package io.github.ccch1mneyyy.dsh_app.push_relay

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL

class PushRelayPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private lateinit var appContext: Context
    private lateinit var store: PushRelayStore
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var activity: Activity? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        store = PushRelayStore(appContext)
        methodChannel = MethodChannel(binding.binaryMessenger, "dsh/push_relay")
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(binding.binaryMessenger, "dsh/push_relay/status")
        eventChannel.setStreamHandler(this)

        if (store.hasEnabled()) {
            runCatching { PushRelayService.sync(appContext) }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        PushRelayService.statusListener = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        PushRelayService.statusListener = { payload ->
            mainHandler.post {
                eventSink?.success(payload)
            }
        }
        for (item in PushRelayService.snapshotStatuses()) {
            mainHandler.post {
                eventSink?.success(item)
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        PushRelayService.statusListener = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAll" -> {
                val list = store.getAll().map { cfg ->
                    val base = cfg.toMap().toMutableMap()
                    val live = PushRelayService.statusFor(cfg.hostId)
                    if (live != null) {
                        live["state"]?.let { base["liveState"] = it }
                        live["detail"]?.let { base["liveDetail"] = it }
                        live["lastConnectedAt"]?.let { base["liveConnectedAt"] = it }
                        live["lastEventAt"]?.let { base["liveEventAt"] = it }
                    }
                    base
                }
                result.success(list)
            }

            "saveHost" -> {
                val hostId = call.argument<String>("hostId")?.trim().orEmpty()
                if (hostId.isEmpty()) {
                    result.error("bad_args", "hostId is required", null)
                    return
                }
                val hostName = call.argument<String>("hostName")?.trim().orEmpty()
                val subscribeUrl = call.argument<String>("subscribeUrl")?.trim().orEmpty()
                val token = call.argument<String>("token")?.trim().orEmpty()
                val enabled = call.argument<Boolean>("enabled") ?: false
                store.save(hostId, hostName.ifEmpty { hostId }, subscribeUrl, token, enabled)
                runCatching { PushRelayService.sync(appContext) }
                result.success(null)
            }

            "removeHost" -> {
                val hostId = call.argument<String>("hostId")?.trim().orEmpty()
                if (hostId.isNotEmpty()) {
                    store.remove(hostId)
                    runCatching { PushRelayService.sync(appContext) }
                }
                result.success(null)
            }

            "setActiveView" -> {
                val hostId = call.argument<String>("hostId")
                val sessionId = call.argument<String>("sessionId")
                val foreground = call.argument<Boolean>("foreground") ?: false
                PushRelayService.setActiveView(hostId, sessionId, foreground)
                result.success(null)
            }

            "sendTest" -> {
                val subscribeUrl = call.argument<String>("subscribeUrl")?.trim().orEmpty()
                val token = call.argument<String>("token")?.trim().orEmpty()
                if (subscribeUrl.isEmpty() || token.isEmpty()) {
                    result.success(mapOf("ok" to false, "status" to 0, "error" to "订阅地址或令牌为空"))
                    return
                }
                Thread({
                    val res = performSendTest(subscribeUrl, token)
                    mainHandler.post { result.success(res) }
                }, "dsh-push-test").start()
            }

            "openChannelSettings" -> {
                openChannelSettings()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun performSendTest(subscribeUrl: String, token: String): Map<String, Any> {
        val base = subscribeUrl.trimEnd('/')
        val target = "$base/test"
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(target).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 10_000
                readTimeout = 10_000
                doOutput = true
                setRequestProperty("Authorization", "Bearer $token")
                setRequestProperty("Content-Type", "application/json")
            }
            conn.outputStream.use { it.write("{}".toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val ok = code in 200..299
            val err = if (ok) "" else "HTTP $code"
            mapOf("ok" to ok, "status" to code, "error" to err)
        } catch (e: Exception) {
            mapOf("ok" to false, "status" to 0, "error" to (e.message ?: e.javaClass.simpleName))
        } finally {
            runCatching { conn?.disconnect() }
        }
    }

    private fun openChannelSettings() {
        PushRelayService.ensureChannel(appContext)
        val ctx = activity ?: appContext
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName)
                putExtra(Settings.EXTRA_CHANNEL_ID, PushRelayService.CHANNEL_ID)
            }
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName)
            }
        }
        if (activity == null) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            ctx.startActivity(intent)
        } catch (_: Exception) {
            val fallback = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, appContext.packageName)
                if (activity == null) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            runCatching { ctx.startActivity(fallback) }
        }
    }
}
