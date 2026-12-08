package io.github.ccch1mneyyy.dsh_app.push_relay

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class PushRelayBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED) {
            return
        }
        val app = context.applicationContext
        if (PushRelayStore(app).hasEnabled()) {
            runCatching { PushRelayService.sync(app) }
        }
    }
}
