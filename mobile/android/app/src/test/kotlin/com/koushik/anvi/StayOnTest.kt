package com.koushik.anvi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When the service that keeps Karen running starts and stops, from what the user and her work do. */
class StayOnTest {
    private val did = mutableListOf<String>()
    private val stayOn = StayOn(
        object : StayOn.Service {
            override fun start() { did.add("start") }
            override fun stop() { did.add("stop") }
        },
        closeEngine = { did.add("close") },
    ).apply {
        windowOpened()
        windowInFront(true)
    }

    @Test
    fun `a question answered on screen starts nothing`() {
        stayOn.hold()
        stayOn.release()
        assertEquals(emptyList<String>(), did)
    }

    @Test
    fun `leaving with nothing to do starts nothing, and her engine closes with her window`() {
        stayOn.windowInFront(false)
        assertFalse(stayOn.keepsEngine)
        stayOn.windowClosed()
        assertEquals(emptyList<String>(), did)
    }

    @Test
    fun `leaving in the middle starts it, and the end of the work stops it`() {
        stayOn.hold()
        stayOn.windowInFront(false)
        assertEquals(listOf("start"), did)
        stayOn.release()
        assertEquals(listOf("start", "stop"), did)
    }

    @Test
    fun `coming back stops it, and leaving again starts it again`() {
        stayOn.hold()
        stayOn.windowInFront(false)
        stayOn.windowInFront(true)
        stayOn.windowInFront(false)
        assertEquals(listOf("start", "stop", "start"), did)
    }

    @Test
    fun `swiped away in the middle, her engine goes on and closes after the work`() {
        stayOn.hold()
        stayOn.windowInFront(false)
        assertTrue(stayOn.keepsEngine)
        stayOn.windowClosed()
        assertEquals(listOf("start"), did)
        stayOn.release()
        assertEquals(listOf("start", "stop", "close"), did)
    }

    @Test
    fun `swiped away and opened again before the end, her engine stays`() {
        stayOn.hold()
        stayOn.windowInFront(false)
        stayOn.windowClosed()
        stayOn.windowOpened()
        stayOn.windowInFront(true)
        stayOn.release()
        assertEquals(listOf("start", "stop"), did)
    }

    @Test
    fun `with the listening service on, no second one is started and her engine stays`() {
        stayOn.listening = true
        stayOn.hold()
        stayOn.windowInFront(false)
        stayOn.windowClosed()
        stayOn.release()
        assertEquals(emptyList<String>(), did)
        assertTrue(stayOn.keepsEngine)
    }

    @Test
    fun `refused by Android, her window closes everything, and the next question tries again`() {
        stayOn.hold()
        stayOn.windowInFront(false)
        stayOn.refused()
        assertFalse(stayOn.keepsEngine)
        stayOn.windowClosed()
        assertFalse(stayOn.held)
        stayOn.windowOpened()
        stayOn.windowInFront(true)
        stayOn.hold()
        stayOn.windowInFront(false)
        assertEquals(listOf("start", "start"), did)
    }
}
