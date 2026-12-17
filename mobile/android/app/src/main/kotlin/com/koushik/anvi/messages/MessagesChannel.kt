package com.koushik.anvi.messages

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The `karen/messages` channel: Dart reads what the listener kept, and manages the Chosen chats.
 *
 * - `newMessages(afterId)` -> list of {id, app, chat, sender, text, postedAt, isGroup, mentionsUser, replyKey?}
 * - `chatsSeen()` -> chat names seen in the last 7 days
 * - `chosenChats()` / `setChosenChats(list)`
 * - `forgetMessages()`
 * - `sendReply(replyKey, text)` -> {sent} or {error}
 * - `setUserNames(list)`: the names the user goes by, for noticing mentions in groups
 *
 * Store work runs on [MessageWork]'s thread; results go back on the main thread.
 */
object MessagesChannel {
    const val NAME = "karen/messages"

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val filter = MessageFilter(clock = System::currentTimeMillis)
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            MessageWork.run({ handle(call, app, filter) }) { outcome ->
                outcome.fold(
                    { if (it === NotImplemented) result.notImplemented() else result.success(it) },
                    { result.error("messages", it.message, null) },
                )
            }
        }
    }

    private object NotImplemented

    private fun handle(call: MethodCall, app: Context, filter: MessageFilter): Any? {
        val store = MessageStore.get(app)
        return when (call.method) {
            "newMessages" -> {
                store.prune(filter.retentionCutoff())
                store.after(afterId(call), ReplyActions::has)
            }
            "chatsSeen" -> {
                store.prune(filter.retentionCutoff())
                store.chatsSeen()
            }
            "chosenChats" -> store.chosen()
            "setChosenChats" -> store.setChosen(stringList(call, "chats"), filter).let { null }
            "forgetMessages" -> store.forgetMessages().let { null }
            "setUserNames" -> store.setUserNames(stringList(call, "names")).let { null }
            "sendReply" -> {
                val key = call.argument<String>("replyKey")
                val text = call.argument<String>("text")
                if (key == null || text == null) mapOf("error" to "bad arguments") else ReplyActions.send(app, key, text)
            }
            else -> NotImplemented
        }
    }

    /** `afterId` sent bare or as {afterId}; missing means from the start. */
    private fun afterId(call: MethodCall): Long = when (val a = call.arguments) {
        is Number -> a.toLong()
        is Map<*, *> -> (a["afterId"] as? Number)?.toLong() ?: 0L
        else -> 0L
    }

    /** A list of strings sent bare or as {[field]}. */
    private fun stringList(call: MethodCall, field: String): List<String> {
        val list = when (val a = call.arguments) {
            is List<*> -> a
            is Map<*, *> -> a[field] as? List<*> ?: emptyList<Any>()
            else -> emptyList<Any>()
        }
        return list.filterIsInstance<String>()
    }
}
