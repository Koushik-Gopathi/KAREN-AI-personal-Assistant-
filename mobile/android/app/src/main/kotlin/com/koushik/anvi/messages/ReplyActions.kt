package com.koushik.anvi.messages

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput

/** Which of a notification's text boxes is its reply box (the names WhatsApp and Android use). */
object ReplyKeys {
    private val REPLY = listOf("reply", "android.intent.extra.text")

    /** [wear]: on the actions meant for a watch, any box whose name says "input" counts too. */
    fun isReply(resultKey: String?, wear: Boolean): Boolean {
        val key = resultKey?.lowercase().orEmpty()
        if (key.isEmpty()) return false
        return REPLY.any { key.contains(it) } || (wear && key.contains("input"))
    }
}

/** A notification's reply button: fills in its reply box and presses it, as a watch or the shade would. */
class ReplyAction(private val intent: PendingIntent, private val inputs: Array<RemoteInput>) {
    fun send(context: Context, text: String) {
        val fill = Intent()
        val results = Bundle().apply { inputs.forEach { putCharSequence(it.resultKey, text) } }
        RemoteInput.addResultsToIntent(inputs, fill, results)
        intent.send(context, 0, fill)
    }

    companion object {
        /** The notification's reply action: on the notification itself, else among its watch actions. */
        fun find(n: Notification): ReplyAction? {
            for (i in 0 until NotificationCompat.getActionCount(n)) {
                withReplyBox(NotificationCompat.getAction(n, i), wear = false)?.let { return it }
            }
            for (action in NotificationCompat.WearableExtender(n).actions) {
                withReplyBox(action, wear = true)?.let { return it }
            }
            return null
        }

        private fun withReplyBox(action: NotificationCompat.Action?, wear: Boolean): ReplyAction? {
            val intent = action?.actionIntent ?: return null
            val inputs = action.remoteInputs ?: return null
            return if (inputs.any { ReplyKeys.isReply(it.resultKey, wear) }) ReplyAction(intent, inputs) else null
        }
    }
}

/**
 * The reply actions (RemoteInput) of chat notifications that are still showing, keyed by the
 * notification's key. Held in memory only: the action stops working once the notification is gone.
 * At most [MAX] are held; past that the oldest goes, in case a removal was never reported. They live in the
 * `:messages` process, with the listener that finds them.
 */
object ReplyActions {
    private const val MAX = 50
    private val actions = NewestOnly<ReplyAction>(MAX)

    fun hold(key: String, action: ReplyAction) = actions.put(key, action)

    fun release(key: String) = actions.remove(key)

    fun has(key: String): Boolean = actions.contains(key)

    /** Sends [text] through the held reply action: `{sent: true}` or `{error: ...}`. */
    fun send(context: Context, key: String, text: String): Map<String, Any> {
        if (text.isBlank()) return mapOf("error" to "empty")
        val action = actions[key] ?: return mapOf("error" to "gone")
        return try {
            action.send(context, text)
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
