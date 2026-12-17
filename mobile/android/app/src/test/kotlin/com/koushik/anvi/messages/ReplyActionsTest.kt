package com.koushik.anvi.messages

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReplyActionsTest {
    @Test
    fun `holds at most the newest entries, dropping the oldest first`() {
        val held = NewestOnly<Int>(max = 50)

        for (i in 1..51) held.put("n$i", i)

        assertFalse(held.contains("n1"))
        assertTrue(held.contains("n2"))
        assertEquals(51, held["n51"])
        assertEquals(50, held.size)
    }

    @Test
    fun `holding a notification again makes it the newest`() {
        val held = NewestOnly<Int>(max = 2)

        held.put("a", 1)
        held.put("b", 2)
        held.put("a", 3) // the chat's notification was reposted
        held.put("c", 4)

        assertEquals(3, held["a"])
        assertFalse(held.contains("b"))
    }

    @Test
    fun `a released notification is forgotten`() {
        val held = NewestOnly<Int>(max = 2)
        held.put("a", 1)

        held.remove("a")

        assertFalse(held.contains("a"))
    }
}
