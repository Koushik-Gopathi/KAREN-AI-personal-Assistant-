package com.koushik.anvi.messages

import android.content.Context
import notification.listener.service.models.Action
import java.util.concurrent.ConcurrentHashMap

/**
 * The reply actions (RemoteInput) of chat notifications that are still showing, keyed by the
 * notification's key. Held in memory only: the action stops working once the notification is gone.
 */
object ReplyActions {
    private val actions = ConcurrentHashMap<String, Action>()

    fun hold(key: String, action: Action) {
        actions[key] = action
    }

    fun release(key: String) {
        actions.remove(key)
    }

    fun has(key: String): Boolean = actions.containsKey(key)

    /** Sends [text] through the held reply action: `{sent: true}` or `{error: ...}`. */
    fun send(context: Context, key: String, text: String): Map<String, Any> {
        if (text.isBlank()) return mapOf("error" to "empty")
        val action = actions[key] ?: return mapOf("error" to "gone")
        return try {
            action.sendReply(context, text)
            mapOf("sent" to true)
        } catch (e: Exception) {
            actions.remove(key) // a cancelled PendingIntent won't work again
            mapOf("error" to "gone")
        }
    }
}
