package com.koushik.anvi.messages

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Many or long kept messages still reach Karen's app, a page at a time, each small enough to cross processes. */
class MessagePagesTest {
    private fun message(id: Long, text: String = "hi") = mapOf<String, Any?>(
        "id" to id, "app" to "whatsapp", "chat" to "Amma", "sender" to "Amma", "text" to text,
        "postedAt" to 1766000000000L + id, "isGroup" to false, "mentionsUser" to false,
    )

    /** What the `:messages` process would answer for "newMessages after id", from [kept], through the wire. */
    private fun process(kept: List<Map<String, Any?>>, budget: Int, asked: MutableList<Long>): (Long) -> Map<*, *> = { after ->
        asked.add(after)
        val answer = Wire.encode(MessagePages.page(kept.filter { (it["id"] as Long) > after }, budget))
        assertTrue("an answer of ${answer.length} characters is too big to cross", answer.length <= budget)
        Wire.decode(answer) as Map<*, *>
    }

    @Test
    fun `a few messages come in one answer`() {
        val asked = mutableListOf<Long>()
        val kept = (1L..3L).map { message(it) }

        val got = MessagePages.all(0, process(kept, 10_000, asked))

        assertEquals(kept, got)
        assertEquals(listOf(0L), asked)
    }

    @Test
    fun `more than fits in one answer arrive in order, over several`() {
        val asked = mutableListOf<Long>()
        val kept = (1L..40L).map { message(it, "x".repeat(300)) }

        val got = MessagePages.all(0, process(kept, 2_000, asked))

        assertEquals(kept, got)
        assertTrue(asked.size > 1)
    }

    @Test
    fun `nothing new is an empty list`() {
        assertEquals(emptyList<Any?>(), MessagePages.all(5, process(emptyList(), 2_000, mutableListOf())))
    }

    @Test
    fun `a message too long for a page has its words cut, and the rest still arrive`() {
        val kept = listOf(message(1), message(2, "y".repeat(5_000)), message(3))

        val got = MessagePages.all(0, process(kept, 2_000, mutableListOf()))

        assertEquals(listOf(1L, 2L, 3L), got.map { (it as Map<*, *>)["id"] })
        assertTrue((got[1] as Map<*, *>)["text"].toString().startsWith("yyyy"))
    }
}
