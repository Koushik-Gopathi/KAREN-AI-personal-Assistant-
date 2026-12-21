package com.koushik.anvi.assist

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.voice.VoiceInteractionSession
import android.util.Log
import com.koushik.anvi.MainActivity
import com.koushik.anvi.screen.ScreenChannel
import com.koushik.anvi.screen.ScreenResult

/**
 * One use of the assistant gesture, from Android's session to Karen. It starts her engine if it isn't running, and
 * tells Dart as a "pressed" event on her icon, so it goes through the same flow as a tap on it. It keeps the
 * screen text Android handed over until Karen asks for it, and forgets it when she is done. Main thread only.
 */
object AssistPress {
    private const val WAIT_MS = 1500L
    private val main = Handler(Looper.getMainLooper())
    private var session: VoiceInteractionSession? = null
    private var pressing = false
    private var handed: ScreenResult? = null
    private var arrived = true
    private val waiting = mutableListOf<(ScreenResult?) -> Unit>()

    fun started(session: VoiceInteractionSession, withText: Boolean) {
        Log.i(TAG, "pressed at ${SystemClock.uptimeMillis()}")
        if (this.session !== session) this.session?.hide()
        this.session = session
        pressing = true
        handed = null
        arrived = !withText
        MainActivity.engine(session.context)
        ScreenChannel.event("pressed")
    }

    /** What Android handed over: null when it handed nothing, or text of Karen's own screen. */
    fun handed(result: ScreenResult?) {
        handed = result
        arrived = true
        flush()
    }

    /** Android closed the session (the home button, the screen going off): Karen's turn goes on without it. */
    fun hidden(session: VoiceInteractionSession) {
        if (this.session === session) this.session = null
    }

    /**
     * The screen text this press brought, or null when there is none (or no press), so the screen reader is asked
     * instead. Waits a moment if Android is still sending it.
     */
    fun screen(done: (ScreenResult?) -> Unit) {
        if (!pressing) return done(null)
        if (arrived) return done(handed)
        waiting.add(done)
        main.postDelayed({
            arrived = true
            flush()
        }, WAIT_MS)
    }

    /** Karen is done with this press: the text is forgotten, and Android's session closed. */
    fun ended() {
        pressing = false
        handed = null
        arrived = true
        flush()
        session?.hide()
        session = null
    }

    private fun flush() {
        val ready = waiting.toList()
        waiting.clear()
        ready.forEach { it(handed) }
    }

    private const val TAG = "KarenAssist"
}
