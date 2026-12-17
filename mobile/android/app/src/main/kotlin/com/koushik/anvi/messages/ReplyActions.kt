package com.koushik.anvi.messages

import android.content.Context
import notification.listener.service.models.Action

/**
 * The reply actions (RemoteInput) of chat notifications that are still showing, keyed by the
 * notification's key. Held in memory only: the action stops working once the notification is gone.
 * At most [MAX] are held; past that the oldest goes, in case a removal was never reported.
 */
object ReplyActions {
    private const val MAX = 50
    private val actions = NewestOnly<Action>(MAX)

    fun hold(key: String, action: Action) = actions.put(key, action)

    fun release(key: String) = actions.remove(key)

    fun has(key: String): Boolean = actions.contains(key)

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

/** A thread-safe map that keeps only the [max] most recently put entries. */
class NewestOnly<V>(private val max: Int) {
    private val map = LinkedHashMap<String, V>()

    @Synchronized
    fun put(key: String, value: V) {
        map.remove(key) // a re-put counts as newest
        map[key] = value
        while (map.size > max) map.remove(map.keys.first())
    }

    @Synchronized
    fun remove(key: String) {
        map.remove(key)
    }

    @Synchronized
    operator fun get(key: String): V? = map[key]

    @Synchronized
    fun contains(key: String): Boolean = map.containsKey(key)

    val size: Int
        @Synchronized get() = map.size
}
