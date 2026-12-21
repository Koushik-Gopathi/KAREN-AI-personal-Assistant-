package com.koushik.anvi

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException

/**
 * One question to a service of Karen's that runs in another of her small processes (`:screen`, `:messages`), and
 * its answer, through a Messenger. Karen's app binds the service only until the answer comes, so nothing in her
 * app is held up by it.
 */
object ServiceAsk {
    /**
     * Sends [question] to [service] and hands the answer to [done], once, on the main thread: null when the
     * service can't be reached or doesn't answer within [timeoutMs].
     */
    fun ask(context: Context, service: Class<*>, question: Bundle, timeoutMs: Long, done: (Bundle?) -> Unit) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        var connection: ServiceConnection? = null
        fun finish(answer: Bundle?) {
            val bound = connection ?: return
            connection = null
            main.removeCallbacksAndMessages(null)
            try {
                app.unbindService(bound)
            } catch (e: IllegalArgumentException) {
                // never bound
            }
            done(answer)
        }
        val answers = Messenger(object : Handler(Looper.getMainLooper()) {
            override fun handleMessage(msg: Message) = finish(Bundle(msg.data))
        })
        connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) = try {
                Messenger(binder).send(Message.obtain().apply {
                    data = question
                    replyTo = answers
                })
            } catch (e: RemoteException) {
                finish(null)
            }

            override fun onServiceDisconnected(name: ComponentName) = finish(null)
        }
        main.postDelayed({ finish(null) }, timeoutMs)
        val bound = try {
            app.bindService(Intent(app, service), connection!!, Context.BIND_AUTO_CREATE)
        } catch (e: SecurityException) {
            false
        }
        if (!bound) finish(null)
    }

    /**
     * The service's side: hands each question to [answer] on [looper]'s thread, with a way to send the answer
     * back from any thread.
     */
    fun inbox(looper: Looper, answer: (question: Bundle, reply: (Bundle) -> Unit) -> Unit): Messenger =
        Messenger(object : Handler(looper) {
            override fun handleMessage(msg: Message) {
                val to = msg.replyTo ?: return
                answer(Bundle(msg.data)) { a ->
                    try {
                        to.send(Message.obtain().apply { data = a })
                    } catch (e: RemoteException) {
                        // Karen's app went away before the answer
                    }
                }
            }
        })
}
