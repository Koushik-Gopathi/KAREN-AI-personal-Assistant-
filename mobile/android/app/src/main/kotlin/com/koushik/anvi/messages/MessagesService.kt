package com.koushik.anvi.messages

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import com.koushik.anvi.ServiceAsk
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * The `:messages` process's door: Karen's app asks it what the listener kept and changes the Chosen chats
 * through it, so [MessageStore] has one owner and two processes never write to it. Requests and answers
 * cross as [Wire] text. Work runs on [MessageWork]'s thread.
 *
 * Methods: those of the `karen/messages` channel (see [MessagesChannel]; `newMessages` answers a page of
 * [MessagePages] at a time), plus `status` ("running" or "not_started") and `activeNotifications` (the recent
 * notifications, then the ones showing; null while Android hasn't bound the listener).
 */
class MessagesService : Service() {
    private val filter = MessageFilter(clock = System::currentTimeMillis)

    private val inbox by lazy {
        ServiceAsk.inbox(Looper.getMainLooper()) { question, reply ->
            MessageWork.run {
                reply(
                    try {
                        val (method, args) = Wire.readRequest(question.getString(REQUEST).orEmpty())
                        val result = handle(method, args)
                        Bundle().apply {
                            if (result === NotImplemented) {
                                putBoolean(NOT_IMPLEMENTED, true)
                            } else {
                                putString(ANSWER, Wire.encode(result))
                            }
                        }
                    } catch (e: Exception) {
                        Bundle().apply { putString(FAILURE, e.message ?: e.javaClass.simpleName) }
                    },
                )
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder = inbox.binder

    private object NotImplemented

    private fun handle(method: String, args: Any?): Any? {
        val store = MessageStore.get(this)
        return when (method) {
            "newMessages" -> {
                store.prune(filter.retentionCutoff())
                MessagePages.page(store.after(afterId(args), ReplyActions::has))
            }
            "chatsSeen" -> {
                store.prune(filter.retentionCutoff())
                store.chatsSeen()
            }
            "peopleSeen" -> {
                store.prune(filter.retentionCutoff())
                store.peopleSeen()
            }
            "chosenChats" -> store.chosen()
            "setChosenChats" -> store.setChosen(stringList(args, "chats"), filter).let { null }
            "forgetMessages" -> store.forgetMessages().let { null }
            "setUserNames" -> store.setUserNames(stringList(args, "names")).let { null }
            "sendReply" -> {
                val m = args as? Map<*, *>
                val key = m?.get("replyKey") as? String
                val text = m?.get("text") as? String
                if (key == null || text == null) mapOf("error" to "bad arguments") else ReplyActions.send(this, key, text)
            }
            "status" -> if (KarenNotificationListener.running != null) "running" else "not_started"
            "activeNotifications" -> KarenNotificationListener.running?.seenNow()
            else -> NotImplemented
        }
    }

    /** `afterId` sent bare or as {afterId}; missing means from the start. */
    private fun afterId(args: Any?): Long = when (args) {
        is Number -> args.toLong()
        is Map<*, *> -> (args["afterId"] as? Number)?.toLong() ?: 0L
        else -> 0L
    }

    /** A list of strings sent bare or as {[field]}. */
    private fun stringList(args: Any?, field: String): List<String> {
        val list = when (args) {
            is List<*> -> args
            is Map<*, *> -> args[field] as? List<*> ?: emptyList<Any>()
            else -> emptyList<Any>()
        }
        return list.filterIsInstance<String>()
    }

    companion object {
        private const val REQUEST = "request"
        private const val ANSWER = "answer"
        private const val FAILURE = "failure"
        private const val NOT_IMPLEMENTED = "notImplemented"
        private const val TIMEOUT_MS = 8000L

        /**
         * Asks the `:messages` process and waits for its answer (starting the process if Android had stopped it).
         * Never call it on the main thread, where the answer arrives.
         */
        fun call(context: Context, method: String, args: Any? = null): Any? {
            val latch = CountDownLatch(1)
            var answer: Bundle? = null
            val question = Bundle().apply { putString(REQUEST, Wire.request(method, args)) }
            ServiceAsk.ask(context, MessagesService::class.java, question, TIMEOUT_MS) {
                answer = it
                latch.countDown()
            }
            latch.await(TIMEOUT_MS + 2000, TimeUnit.MILLISECONDS)
            val a = answer ?: throw IOException("the message keeper didn't answer")
            a.getString(FAILURE)?.let { throw IOException(it) }
            if (a.getBoolean(NOT_IMPLEMENTED)) throw NoSuchMethod(method)
            return Wire.decode(a.getString(ANSWER) ?: "null")
        }

        /** Every message kept after [afterId], oldest first, however many pages that takes. */
        fun newMessages(context: Context, afterId: Long): List<Any?> =
            MessagePages.all(afterId) { after ->
                call(context, "newMessages", mapOf("afterId" to after)) as? Map<*, *> ?: emptyMap<String, Any?>()
            }
    }
}

/** No such method in the `:messages` process. */
class NoSuchMethod(method: String) : Exception(method)
