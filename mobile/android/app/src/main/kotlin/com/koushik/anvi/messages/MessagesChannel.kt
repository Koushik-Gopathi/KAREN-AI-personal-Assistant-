package com.koushik.anvi.messages

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The `karen/messages` channel: Dart reads what the listener kept, and manages the Chosen chats.
 *
 * - `newMessages(afterId)` -> list of {id, app, chat, sender, text, postedAt, isGroup, mentionsUser, replyKey?}
 * - `chatsSeen()` -> chat names seen
 * - `chosenChats()` / `setChosenChats(list)`
 * - `forgetMessages()`
 * - `sendReply(replyKey, text)` -> {sent} or {error}
 */
object MessagesChannel {
    const val NAME = "karen/messages"

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val filter = MessageFilter(clock = System::currentTimeMillis)
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            try {
                val store = MessageStore.get(app)
                when (call.method) {
                    "newMessages" -> {
                        store.prune(filter.retentionCutoff())
                        result.success(store.after(afterId(call), ReplyActions::has))
                    }
                    "chatsSeen" -> result.success(store.chatsSeen())
                    "chosenChats" -> result.success(store.chosen())
                    "setChosenChats" -> {
                        store.setChosen(stringList(call), filter)
                        result.success(null)
                    }
                    "forgetMessages" -> {
                        store.forgetMessages()
                        result.success(null)
                    }
                    "sendReply" -> {
                        val key = call.argument<String>("replyKey")
                        val text = call.argument<String>("text")
                        result.success(
                            if (key == null || text == null) mapOf("error" to "bad arguments")
                            else ReplyActions.send(app, key, text),
                        )
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("messages", e.message, null)
            }
        }
    }

    /** `afterId` sent bare or as {afterId}; missing means from the start. */
    private fun afterId(call: MethodCall): Long = when (val a = call.arguments) {
        is Number -> a.toLong()
        is Map<*, *> -> (a["afterId"] as? Number)?.toLong() ?: 0L
        else -> 0L
    }

    /** The chosen list sent bare or as {chats}. */
    private fun stringList(call: MethodCall): List<String> {
        val list = when (val a = call.arguments) {
            is List<*> -> a
            is Map<*, *> -> a["chats"] as? List<*> ?: emptyList<Any>()
            else -> emptyList<Any>()
        }
        return list.filterIsInstance<String>()
    }
}
