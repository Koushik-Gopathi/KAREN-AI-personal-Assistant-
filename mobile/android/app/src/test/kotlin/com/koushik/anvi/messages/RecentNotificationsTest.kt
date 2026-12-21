package com.koushik.anvi.messages

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Read my notifications" also covers ones already cleared from the shade: their words are kept, nothing else. */
class RecentNotificationsTest {
    private fun posted(n: Int, pkg: String = "com.whatsapp", text: String? = "message $n", ongoing: Boolean = false) =
        SeenNotification(pkg, "Rahul", text, ongoing, 1000L + n)

    @Test
    fun `the newest come first, as the app, title, text and time`() {
        val recent = RecentNotifications()
        recent.add(posted(1))
        recent.add(posted(2))

        assertEquals(
            listOf(
                mapOf("packageName" to "com.whatsapp", "title" to "Rahul", "content" to "message 2", "onGoing" to false, "postTime" to 1002L),
                mapOf("packageName" to "com.whatsapp", "title" to "Rahul", "content" to "message 1", "onGoing" to false, "postTime" to 1001L),
            ),
            recent.list(),
        )
    }

    @Test
    fun `only the last 60 are kept`() {
        val recent = RecentNotifications()
        for (n in 1..61) recent.add(posted(n))

        val list = recent.list()
        assertEquals(60, list.size)
        assertEquals("message 61", list.first()["content"])
        assertEquals("message 2", list.last()["content"])
    }

    @Test
    fun `ones with no words, ongoing ones and Karen's own are not kept`() {
        val recent = RecentNotifications()
        recent.add(posted(1, text = null))
        recent.add(posted(2, text = ""))
        recent.add(posted(3, ongoing = true))
        recent.add(posted(4, pkg = "com.koushik.anvi"))

        assertTrue(recent.list().isEmpty())
    }

    @Test
    fun `very long words are cut`() {
        val recent = RecentNotifications()
        recent.add(posted(1, text = "z".repeat(10_000)))

        assertEquals(RecentNotifications.MAX_TEXT, recent.list().single()["content"].toString().length)
    }
}
