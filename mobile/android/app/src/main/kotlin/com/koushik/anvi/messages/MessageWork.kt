package com.koushik.anvi.messages

import android.os.Handler
import android.os.Looper
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** The one background thread for [MessageStore] work, so the listener and the channel never block the main thread. */
object MessageWork {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "karen-messages") }
    private val main = Handler(Looper.getMainLooper())

    fun run(work: () -> Unit) {
        executor.execute(work)
    }

    /** Does [work] in the background, then hands its result (or failure) to [done] on the main thread. */
    fun <T> run(work: () -> T, done: (Result<T>) -> Unit) {
        executor.execute {
            val result = runCatching(work)
            main.post { done(result) }
        }
    }
}
