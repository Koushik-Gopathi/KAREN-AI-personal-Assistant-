package com.koushik.anvi.messages

import android.app.Notification
import android.content.ComponentName
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Karen's notification listener, in the small `:messages` process with no Flutter in it: Android keeps a
 * listener running all the time, and in Karen's app it would keep all of her in memory with it.
 *
 * Messages from Chosen chats and email senders go straight into [MessageStore], so they are kept whether or
 * not Karen's app is running (after a reboot or a swipe-away). The words of recent notifications are kept in
 * memory for "read my notifications". Karen's app reaches all of this through [MessagesService].
 * Notifications are read on the main thread; the store is written on [MessageWork]'s thread.
 */
class KarenNotificationListener : NotificationListenerService() {
    private val filter = MessageFilter(clock = System::currentTimeMillis)

    override fun onListenerConnected() {
        super.onListenerConnected()
        running = this
        // Old messages and chat names go once per connection (and whenever Karen reads); not on every notification.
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
        try {
            recent.add(seen(sbn))
        } catch (e: Exception) {
            Log.w(TAG, "reading a notification failed", e)
        }
        capture(sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        ReplyActions.release(sbn.key)
    }

    /** The recent notifications (newest first), then the ones on the phone now, as `activeNotifications` sends them. */
    fun seenNow(): List<Map<String, Any?>> =
        recent.list() + (activeNotifications ?: emptyArray()).map { seen(it).toMap() }

    private fun seen(sbn: StatusBarNotification): SeenNotification {
        val extras = sbn.notification.extras
        return SeenNotification(
            packageName = sbn.packageName,
            title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
            content = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.take(RecentNotifications.MAX_TEXT),
            onGoing = sbn.isOngoing,
            postTime = sbn.postTime,
        )
    }

    private fun capture(sbn: StatusBarNotification) {
        val app = MessageFilter.APPS[sbn.packageName] ?: return
        val posted = try {
            val reply = if (app == "whatsapp") ReplyAction.find(sbn.notification) else null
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
                capture.personSeen?.let { store.recordPersonSeen(it, sbn.postTime) }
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

        /** The listener while Android has it bound, else null. Only set in the `:messages` process. */
        @Volatile
        var running: KarenNotificationListener? = null
            private set

        private val recent = RecentNotifications()
    }
}
