package com.koushik.anvi.messages

import android.content.ComponentName
import android.service.notification.StatusBarNotification
import android.util.Log
import notification.listener.service.NotificationListener
import notification.listener.service.NotificationUtils

/**
 * The plugin's notification listener (which feeds `read_notifications`), plus native capture: messages
 * from Chosen chats and email senders go straight into [MessageStore], so they are kept even when no
 * Flutter engine is running (after a reboot or a swipe-away). Notifications are read on the main
 * thread; the store is written on [MessageWork]'s thread.
 */
class KarenNotificationListener : NotificationListener() {
    private val filter = MessageFilter(clock = System::currentTimeMillis)

    override fun onListenerConnected() {
        super.onListenerConnected()
        running = this
        // Old messages and chat names go once per connection (and whenever Dart reads); not on every notification.
        MessageWork.run {
            try {
                MessageStore.get(this).prune(filter.retentionCutoff())
            } catch (e: Exception) {
                Log.w(TAG, "pruning failed", e)
            }
        }
        // Pick up what arrived while the listener was unbound, and the reply actions lost with the process.
        try {
            activeNotifications?.forEach(::capture)
        } catch (e: Exception) {
            Log.w(TAG, "reading active notifications failed", e)
        }
    }

    override fun onListenerDisconnected() {
        running = null
        super.onListenerDisconnected()
        // The plugin asks to rebind its own class, which is no longer the declared service.
        try {
            requestRebind(ComponentName(this, KarenNotificationListener::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "rebind failed", e)
        }
    }

    override fun onDestroy() {
        if (running === this) running = null
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        super.onNotificationPosted(sbn)
        capture(sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        super.onNotificationRemoved(sbn)
        ReplyActions.release(sbn.key)
    }

    private fun capture(sbn: StatusBarNotification) {
        val app = MessageFilter.APPS[sbn.packageName] ?: return
        val posted = try {
            val reply = if (app == "whatsapp") NotificationUtils.getQuickReplyAction(sbn.notification, sbn.packageName) else null
            Pair(NotificationReader.read(sbn, reply?.let { sbn.key }), reply)
        } catch (e: Exception) {
            Log.w(TAG, "reading a notification failed", e)
            return
        }
        val (notification, reply) = posted
        MessageWork.run {
            try {
                val store = MessageStore.get(this)
                val capture = filter.capture(notification, store.chosen(), store.userNames())
                capture.chatSeen?.let { store.recordChatSeen(it, app, sbn.postTime) }
                if (capture.kept.isNotEmpty()) {
                    if (reply != null) ReplyActions.hold(sbn.key, reply) // only for Chosen chats
                    store.add(capture.kept)
                }
            } catch (e: Exception) {
                Log.w(TAG, "capture failed", e)
            }
        }
    }

    companion object {
        private const val TAG = "KarenNotifications"

        /** The listener while Android has it bound, else null. */
        @Volatile
        var running: KarenNotificationListener? = null
            private set
    }
}
