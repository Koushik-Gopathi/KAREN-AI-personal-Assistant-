package com.koushik.anvi

/**
 * When Karen has to be kept running for work the user asked for, and when she can be let go. Dart holds it while
 * she works on something. That costs nothing while her window is in front; as the user leaves, [service] starts, and
 * it stops when they come back or the work is done. If the window was closed meanwhile (swiped away), her engine is
 * closed then as well, so nothing of her stays in memory.
 *
 * The service starts while the window is still visible, because Android 12 and later refuse one that starts later,
 * and Android 17 only lets a service that started while visible be heard. No Android types: it runs on a plain JVM.
 * Main thread only.
 */
class StayOn(private val service: Service, private val closeEngine: () -> Unit) {
    interface Service {
        fun start()
        fun stop()
    }

    var held = false
        private set
    private var running = false
    private var inFront = false
    private var closedMeanwhile = false // her window was closed during the work

    /** The listening service runs (background listening, Karen's icon, a long-press): it keeps her running anyway. */
    var listening = false
        set(on) {
            field = on
            update()
        }

    /** Her engine goes on without her window. */
    val keepsEngine get() = listening || running

    fun hold() {
        held = true
        update()
    }

    fun release() {
        held = false
        update()
        if (closedMeanwhile && !listening) closeEngine()
        closedMeanwhile = false
    }

    fun windowOpened() {
        closedMeanwhile = false
    }

    fun windowInFront(yes: Boolean) {
        inFront = yes
        update()
    }

    fun windowClosed() {
        inFront = false
        if (!keepsEngine) held = false // her engine closes with it, and the work too
        closedMeanwhile = held
    }

    /** Android didn't let the service run, or ended it. The work goes on for as long as Android leaves her alone. */
    fun refused() {
        running = false
    }

    private fun update() {
        val needed = held && !inFront && !listening
        if (needed == running) return
        running = needed
        if (needed) service.start() else service.stop()
    }
}
