package com.koushik.anvi.messages

import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService

/**
 * Whether Karen can read notifications, and the ones on the phone now, for Karen's app (the listener itself
 * runs in the `:messages` process). Only Karen's current listener counts as allowed, not one an older version
 * declared.
 */
object NotificationAccess {
    private fun component(context: Context) = ComponentName(context, KarenNotificationListener::class.java)

    /**
     * "off": not allowed by the user; "not_started": allowed, but Android hasn't bound it; or "running".
     * Asks the `:messages` process, so never call it on the main thread.
     */
    fun status(context: Context): String = when {
        !allowed(context) -> "off"
        else -> try {
            MessagesService.call(context, "status") as? String ?: "not_started"
        } catch (e: Exception) {
            "not_started"
        }
    }

    private fun allowed(context: Context): Boolean {
        val component = component(context)
        if (Build.VERSION.SDK_INT >= 27) {
            return context.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
        }
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
        return enabled.split(":").any { ComponentName.unflattenFromString(it) == component }
    }

    /**
     * The recent notifications (words only, newest first), then the ones on the phone now; null when the
     * listener isn't running. Asks the `:messages` process, so never call it on the main thread.
     */
    fun active(context: Context): List<*>? = try {
        MessagesService.call(context, "activeNotifications") as? List<*>
    } catch (e: Exception) {
        null
    }

    /** Android often leaves the listener unbound after an update, though it is still allowed: ask it to bind again. */
    fun rebind(context: Context): Boolean = try {
        val component = component(context)
        val packages = context.packageManager
        packages.setComponentEnabledSetting(
            component, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
        packages.setComponentEnabledSetting(
            component, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        NotificationListenerService.requestRebind(component)
        true
    } catch (e: Exception) {
        false
    }

    /** Opens Karen's own switch where Android has that page, else the list of apps. */
    fun openSettings(context: Context): Boolean {
        val pages = mutableListOf(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        if (Build.VERSION.SDK_INT >= 30) {
            pages.add(0, Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS).putExtra(
                Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, component(context).flattenToString()))
        }
        return pages.any {
            try {
                context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (e: Exception) {
                false
            }
        }
    }
}
