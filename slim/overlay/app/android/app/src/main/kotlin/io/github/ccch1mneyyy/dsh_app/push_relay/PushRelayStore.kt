package io.github.ccch1mneyyy.dsh_app.push_relay

import android.content.Context
import org.json.JSONObject

internal data class PushRelayHostConfig(
    val hostId: String,
    val hostName: String,
    val subscribeUrl: String,
    val token: String,
    val enabled: Boolean,
    val lastEventId: String = "",
    val lastConnectedAt: Long = 0L,
    val lastEventAt: Long = 0L,
    val lastError: String = "",
) {
    fun toMap(): Map<String, Any> = mapOf(
        "hostId" to hostId,
        "hostName" to hostName,
        "subscribeUrl" to subscribeUrl,
        "token" to token,
        "enabled" to enabled,
        "lastEventId" to lastEventId,
        "lastConnectedAt" to lastConnectedAt,
        "lastEventAt" to lastEventAt,
        "lastError" to lastError,
    )
}

internal class PushRelayStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    @Synchronized
    fun getAll(): List<PushRelayHostConfig> {
        val raw = prefs.getString(KEY_HOSTS, null) ?: return emptyList()
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return emptyList()
        val out = ArrayList<PushRelayHostConfig>()
        val keys = root.keys()
        while (keys.hasNext()) {
            val hostId = keys.next()
            val obj = root.optJSONObject(hostId) ?: continue
            out.add(fromJson(hostId, obj))
        }
        return out
    }

    @Synchronized
    fun get(hostId: String): PushRelayHostConfig? {
        val raw = prefs.getString(KEY_HOSTS, null) ?: return null
        val root = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val obj = root.optJSONObject(hostId) ?: return null
        return fromJson(hostId, obj)
    }

    @Synchronized
    fun getEnabled(): List<PushRelayHostConfig> =
        getAll().filter { it.enabled && it.subscribeUrl.isNotBlank() && it.token.isNotBlank() }

    @Synchronized
    fun hasEnabled(): Boolean = getEnabled().isNotEmpty()

    @Synchronized
    fun save(
        hostId: String,
        hostName: String,
        subscribeUrl: String,
        token: String,
        enabled: Boolean,
    ) {
        val root = readRoot()
        val prev = root.optJSONObject(hostId)
        val obj = JSONObject().apply {
            put("hostName", hostName)
            put("subscribeUrl", subscribeUrl.trim())
            put("token", token.trim())
            put("enabled", enabled)
            put("lastEventId", prev?.optString("lastEventId", "") ?: "")
            put("lastConnectedAt", prev?.optLong("lastConnectedAt", 0L) ?: 0L)
            put("lastEventAt", prev?.optLong("lastEventAt", 0L) ?: 0L)
            put("lastError", "")
        }
        root.put(hostId, obj)
        writeRoot(root)
    }

    @Synchronized
    fun remove(hostId: String) {
        val root = readRoot()
        if (root.has(hostId)) {
            root.remove(hostId)
            writeRoot(root)
        }
    }

    @Synchronized
    fun updateStatus(
        hostId: String,
        lastEventId: String? = null,
        lastConnectedAt: Long? = null,
        lastEventAt: Long? = null,
        lastError: String? = null,
    ) {
        val root = readRoot()
        val obj = root.optJSONObject(hostId) ?: return
        if (lastEventId != null) obj.put("lastEventId", lastEventId)
        if (lastConnectedAt != null) obj.put("lastConnectedAt", lastConnectedAt)
        if (lastEventAt != null) obj.put("lastEventAt", lastEventAt)
        if (lastError != null) obj.put("lastError", lastError)
        root.put(hostId, obj)
        writeRoot(root)
    }

    private fun readRoot(): JSONObject {
        val raw = prefs.getString(KEY_HOSTS, null) ?: return JSONObject()
        return runCatching { JSONObject(raw) }.getOrNull() ?: JSONObject()
    }

    private fun writeRoot(root: JSONObject) {
        prefs.edit().putString(KEY_HOSTS, root.toString()).apply()
    }

    private fun fromJson(hostId: String, obj: JSONObject) = PushRelayHostConfig(
        hostId = hostId,
        hostName = obj.optString("hostName", hostId),
        subscribeUrl = obj.optString("subscribeUrl", ""),
        token = obj.optString("token", ""),
        enabled = obj.optBoolean("enabled", false),
        lastEventId = obj.optString("lastEventId", ""),
        lastConnectedAt = obj.optLong("lastConnectedAt", 0L),
        lastEventAt = obj.optLong("lastEventAt", 0L),
        lastError = obj.optString("lastError", ""),
    )

    companion object {
        private const val PREFS_NAME = "dsh_push_relay_v1"
        private const val KEY_HOSTS = "hosts"
    }
}
