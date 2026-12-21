package com.koushik.anvi.screen

import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger

/** Passes one request from Karen's app to [ScreenReaderService] in the `:screen` process, and its answer back. */
class ScreenReadService : Service() {
    private val thread = HandlerThread("karen-screen").apply { start() }
    private val inbox by lazy {
        Messenger(object : Handler(thread.looper) {
            override fun handleMessage(msg: Message) {
                val reply = msg.replyTo ?: return
                val result = read()
                reply.send(Message.obtain().apply {
                    data = Bundle().apply {
                        putString("text", result.text)
                        putBoolean("cut", result.cut)
                        putString("problem", result.problem)
                    }
                })
            }
        })
    }

    /** Some apps, such as browsers, only build their text when it is first asked for: so an empty screen is read again. */
    private fun read(): ScreenResult {
        val reader = ScreenReaderService.running ?: return ScreenResult(problem = ScreenResult.OFF)
        var result = ScreenResult(problem = ScreenResult.EMPTY)
        repeat(3) { attempt ->
            if (attempt > 0) Thread.sleep(400)
            result = try {
                reader.read()
            } catch (e: Exception) {
                ScreenResult(problem = ScreenResult.EMPTY)
            }
            if (result.problem != ScreenResult.EMPTY) return result
        }
        return result
    }

    override fun onBind(intent: Intent?): IBinder = inbox.binder

    override fun onDestroy() {
        thread.quitSafely()
        super.onDestroy()
    }

    companion object {
        private const val TIMEOUT_MS = 5000L

        /** Asks for the screen's text. Bound only for the answer; [done] is called once, on the main thread. */
        fun ask(context: Context, done: (ScreenResult) -> Unit) {
            val app = context.applicationContext
            val main = Handler(Looper.getMainLooper())
            var connection: ServiceConnection? = null
            fun finish(result: ScreenResult) {
                val bound = connection ?: return
                connection = null
                main.removeCallbacksAndMessages(null)
                app.unbindService(bound)
                done(result)
            }
            val answers = Messenger(object : Handler(Looper.getMainLooper()) {
                override fun handleMessage(msg: Message) =
                    finish(ScreenResult(msg.data.getString("text").orEmpty(), msg.data.getBoolean("cut"), msg.data.getString("problem")))
            })
            connection = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName, binder: IBinder) = try {
                    Messenger(binder).send(Message.obtain().apply { replyTo = answers })
                } catch (e: Exception) {
                    finish(ScreenResult(problem = ScreenResult.EMPTY))
                }

                override fun onServiceDisconnected(name: ComponentName) = finish(ScreenResult(problem = ScreenResult.EMPTY))
            }
            main.postDelayed({ finish(ScreenResult(problem = ScreenResult.EMPTY)) }, TIMEOUT_MS)
            if (!app.bindService(Intent(app, ScreenReadService::class.java), connection!!, Context.BIND_AUTO_CREATE)) {
                finish(ScreenResult(problem = ScreenResult.OFF))
            }
        }
    }
}
