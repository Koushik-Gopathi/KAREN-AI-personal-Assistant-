package com.koushik.anvi.messages

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The `karen/messages` channel: Dart reads what the listener kept, and manages the Chosen chats.
 *
 * - `newMessages(afterId)` -> list of {id, app, chat, sender, text, postedAt, isGroup, mentionsUser, replyKey?}
 * - `chatsSeen()` -> chat names seen in the last 7 days
 * - `peopleSeen()` -> list of {name, at}: whom the user has a WhatsApp chat with, no groups, seen in the last 7 days
 * - `chosenChats()` / `setChosenChats(list)`
 * - `forgetMessages()`
 * - `sendReply(replyKey, text)` -> {sent} or {error}
 * - `setUserNames(list)`: the names the user goes by, for noticing mentions in groups
 *
 * The listener and the store live in the `:messages` process: each call is passed on to [MessagesService]
 * from [MessageWork]'s thread, and its result goes back on the main thread.
 */
object MessagesChannel {
    const val NAME = "karen/messages"

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            MessageWork.run({
                if (call.method == "newMessages") {
                    MessagesService.newMessages(app, afterId(call.arguments))
                } else {
                    MessagesService.call(app, call.method, call.arguments)
                }
            }) { outcome ->
                outcome.fold(
                    { result.success(it) },
                    { if (it is NoSuchMethod) result.notImplemented() else result.error("messages", it.message, null) },
                )
            }
        }
    }

    /** `afterId` sent bare or as {afterId}; missing means from the start. */
    private fun afterId(args: Any?): Long = when (args) {
        is Number -> args.toLong()
        is Map<*, *> -> (args["afterId"] as? Number)?.toLong() ?: 0L
        else -> 0L
    }
}
