package com.koushik.anvi.screen

import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.HandlerThread
import android.os.IBinder
import com.koushik.anvi.ServiceAsk

/** Passes one request from Karen's app to [ScreenReaderService] in the `:screen` process, and its answer back. */
class ScreenReadService : Service() {
    private val thread = HandlerThread("karen-screen").apply { start() }
    private val inbox by lazy {
        ServiceAsk.inbox(thread.looper) { _, reply ->
            val result = read()
            reply(Bundle().apply {
                putString("text", result.text)
                putBoolean("cut", result.cut)
                putString("problem", result.problem)
            })
        }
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
        fun ask(context: Context, done: (ScreenResult) -> Unit) =
            ServiceAsk.ask(context, ScreenReadService::class.java, Bundle(), TIMEOUT_MS) { a ->
                done(
                    if (a == null) ScreenResult(problem = ScreenResult.EMPTY)
                    else ScreenResult(a.getString("text").orEmpty(), a.getBoolean("cut"), a.getString("problem")),
                )
            }
    }
}
