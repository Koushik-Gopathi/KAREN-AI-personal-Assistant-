package com.koushik.anvi.messages

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService

/**
 * Whether Karen can read notifications, and the ones on the phone now.
 *
 * The plugin's own versions can't be used: its permission check is true when *any* listener of this app
 * was ever allowed (such as the one before [KarenNotificationListener]), and its Dart side crashes on
 * every active notification because a field it requires is never sent.
 */
object NotificationAccess {
    private fun component(context: Context) = ComponentName(context, KarenNotificationListener::class.java)

    /** "off": not allowed by the user; "not_started": allowed, but Android hasn't bound it; or "running". */
    fun status(context: Context): String = when {
        !allowed(context) -> "off"
        KarenNotificationListener.running == null -> "not_started"
        else -> "running"
    }

    private fun allowed(context: Context): Boolean {
        val component = component(context)
        if (Build.VERSION.SDK_INT >= 27) {
            return context.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
        }
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
        return enabled.split(":").any { ComponentName.unflattenFromString(it) == component }
    }

    /** The notifications on the phone now, or null when the listener isn't running. */
    fun active(): List<Map<String, Any?>>? {
        val posted = KarenNotificationListener.running?.activeNotifications ?: return null
        return posted.map { sbn ->
            val extras = sbn.notification.extras
            mapOf(
                "packageName" to sbn.packageName,
                "title" to extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
                "content" to extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
                "onGoing" to sbn.isOngoing,
                "postTime" to sbn.postTime,
            )
        }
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
