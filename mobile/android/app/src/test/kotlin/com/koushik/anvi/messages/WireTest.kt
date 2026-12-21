package com.koushik.anvi.messages

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What crosses from Karen's app to the `:messages` process and back, as text. */
class WireTest {
    private fun roundTrip(value: Any?): Any? = Wire.decode(Wire.encode(value))

    @Test
    fun `a kept message arrives as it was sent`() {
        val message = mapOf(
            "id" to 41L,
            "app" to "whatsapp",
            "chat" to "Class group",
            "sender" to "Rahul",
            "text" to "lab record \"due\" Friday\nbring the \\ file, ₹200 😀",
            "postedAt" to 1766000000123L,
            "isGroup" to true,
            "mentionsUser" to false,
            "replyKey" to "0|com.whatsapp|1|null|10123",
        )

        assertEquals(message, roundTrip(message))
    }

    @Test
    fun `lists, nothing and control characters survive`() {
        val value = mapOf(
            "chats" to listOf("Amma", "Class group", ""),
            "notifications" to null,
            "text" to "tab\there\u0001end",
            "nested" to listOf(mapOf("a" to listOf(1L, 2L)), emptyMap<String, Any?>(), emptyList<Any?>()),
        )

        assertEquals(value, roundTrip(value))
    }

    @Test
    fun `whole numbers stay whole, so ids are still ids on the other side`() {
        assertEquals(9007199254740993L, roundTrip(9007199254740993L))
        assertEquals(7L, roundTrip(7)) // an Int comes back as a Long
        assertEquals(-3L, roundTrip(-3L))
        assertEquals(1.5, roundTrip(1.5))
    }

    @Test
    fun `a request names its method and carries its arguments`() {
        val request = Wire.request("setChosenChats", mapOf("chats" to listOf("Amma")))

        val (method, args) = Wire.readRequest(request)

        assertEquals("setChosenChats", method)
        assertEquals(mapOf("chats" to listOf("Amma")), args)
    }

    @Test
    fun `a request with no arguments has none`() {
        val (method, args) = Wire.readRequest(Wire.request("chatsSeen", null))

        assertEquals("chatsSeen", method)
        assertNull(args)
    }

    @Test
    fun `broken text is a failure, not a crash`() {
        assertTrue(runCatching { Wire.decode("{\"a\": [1, 2") }.isFailure)
        assertTrue(runCatching { Wire.decode("nonsense") }.isFailure)
        assertFalse(runCatching { Wire.decode(" true ") }.isFailure)
    }
}
