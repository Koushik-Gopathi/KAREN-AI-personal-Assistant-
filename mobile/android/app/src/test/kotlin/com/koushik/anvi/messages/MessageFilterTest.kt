package com.koushik.anvi.messages

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageFilterTest {
    private val now = 1_765_800_000_000L // any fixed instant works
    private val minute = 60_000L
    private val day = 24 * 60 * minute
    private val filter = MessageFilter(clock = { now })

    private fun whatsApp(
        chat: String?,
        vararg messages: PostedMessage,
        isGroup: Boolean = false,
        replyKey: String? = null,
        userNames: List<String> = emptyList(),
    ) = PostedNotification(
        pkg = "com.whatsapp",
        chat = chat,
        isGroup = isGroup,
        messages = messages.toList(),
        replyKey = replyKey,
        userNames = userNames,
    )

    private fun email(pkg: String, sender: String, address: String?, text: String) = PostedNotification(
        pkg = pkg,
        chat = sender,
        isGroup = false,
        messages = listOf(PostedMessage(sender, text, now - minute, senderAddress = address)),
        replyKey = "email-reply",
    )

    private fun msg(sender: String?, text: String, minutesAgo: Long = 1) =
        PostedMessage(sender = sender, text = text, postedAt = now - minutesAgo * minute)

    private fun keptTexts(n: PostedNotification, chosen: List<String>) = filter.capture(n, chosen).kept.map { it.text }

    // --- Chosen chats ---

    @Test
    fun `keeps a message from a Chosen chat and drops one from any other chat`() {
        val chosen = listOf("Ravi")

        val fromRavi = filter.capture(whatsApp("Ravi", msg("Ravi", "Are you coming to the lab?")), chosen)
        val fromAsha = filter.capture(whatsApp("Asha", msg("Asha", "Are you coming to the lab?")), chosen)

        assertEquals(1, fromRavi.kept.size)
        val kept = fromRavi.kept.single()
        assertEquals("whatsapp", kept.app)
        assertEquals("Ravi", kept.chat)
        assertEquals("Ravi", kept.sender)
        assertEquals("Are you coming to the lab?", kept.text)
        assertEquals(now - 60_000, kept.postedAt)
        assertTrue(fromAsha.kept.isEmpty())
    }

    @Test
    fun `a Chosen chat matches only the chat with the same name, ignoring case, spaces and punctuation`() {
        val group = whatsApp("CSE-B class 2026", msg("Priya", "Exam on Friday"), isGroup = true)

        assertEquals(listOf("Exam on Friday"), keptTexts(group, listOf("cse-b class 2026")))
        assertEquals(listOf("Exam on Friday"), keptTexts(group, listOf("CSE B Class 2026")))
        assertTrue(keptTexts(group, listOf("CSE B")).isEmpty())
    }

    @Test
    fun `choosing a person does not also keep a longer chat that starts with their name`() {
        val family = whatsApp("Amma's family", msg("Ravi", "Dinner at 8"), isGroup = true)
        val amma = whatsApp("Amma", msg("Amma", "Call me"))

        assertTrue(keptTexts(family, listOf("Amma")).isEmpty())
        assertEquals(listOf("Call me"), keptTexts(amma, listOf("Amma")))
    }

    @Test
    fun `a loose match needs whole words, so a short name does not catch a longer one`() {
        val ramesh = whatsApp("Ramesh", msg("Ramesh", "hi"))
        val memes = whatsApp("College memes", msg("Kiran", "lol"), isGroup = true)

        assertTrue(keptTexts(ramesh, listOf("Ram")).isEmpty())
        assertTrue(keptTexts(memes, listOf("College notices")).isEmpty())
    }

    @Test
    fun `a chosen person's messages in a group that is not chosen are not kept`() {
        val group = whatsApp("Hostel B", msg("Ravi", "Party tonight"), isGroup = true)

        assertTrue(keptTexts(group, listOf("Ravi")).isEmpty())
    }

    @Test
    fun `keeps nothing from apps other than WhatsApp, Gmail and Outlook`() {
        val telegram = whatsApp("Ravi", msg("Ravi", "hi")).copy(pkg = "org.telegram.messenger")

        assertTrue(keptTexts(telegram, listOf("Ravi")).isEmpty())
        assertEquals("whatsapp", filter.capture(whatsApp("Ravi", msg("Ravi", "hi")).copy(pkg = "com.whatsapp.w4b"), listOf("Ravi")).kept.single().app)
    }

    @Test
    fun `does not keep the user's own messages`() {
        val chat = whatsApp("Ravi", msg("Ravi", "Coming?", 3), msg(null, "Yes, 10 min", 2))

        assertEquals(listOf("Coming?"), keptTexts(chat, listOf("Ravi")))
    }

    @Test
    fun `skips group summaries and ongoing notifications`() {
        val summary = whatsApp("Ravi", msg("Ravi", "2 new messages")).copy(isGroupSummary = true)
        val ongoing = whatsApp("Ravi", msg("Ravi", "Checking for new messages")).copy(isOngoing = true)

        assertTrue(filter.capture(summary, listOf("Ravi")).kept.isEmpty())
        assertNull(filter.capture(summary, listOf("Ravi")).chatSeen)
        assertTrue(filter.capture(ongoing, listOf("Ravi")).kept.isEmpty())
    }

    // --- Email senders ---

    @Test
    fun `an email domain matches senders at that domain and its subdomains`() {
        val college = email("com.google.android.gm", "Prof. Meera", "meera@amrita.edu", "Assignment 3 due 19 Dec")
        val dept = email("com.microsoft.office.outlook", "CSE Office", "office@cse.amrita.edu", "Lab moved")
        val other = email("com.google.android.gm", "Shop", "deals@notamrita.edu", "Sale")

        assertEquals("gmail", filter.capture(college, listOf("amrita.edu")).kept.single().app)
        assertEquals("outlook", filter.capture(dept, listOf("@amrita.edu")).kept.single().app)
        assertTrue(keptTexts(other, listOf("amrita.edu")).isEmpty())
    }

    @Test
    fun `an email sender can be chosen by name or by full address`() {
        val meera = email("com.google.android.gm", "Prof. Meera", "meera@amrita.edu", "Viva on Monday")

        assertEquals(listOf("Viva on Monday"), keptTexts(meera, listOf("Prof Meera")))
        assertEquals(listOf("Viva on Monday"), keptTexts(meera, listOf("Meera@Amrita.edu")))
        assertTrue(keptTexts(meera, listOf("ravi@amrita.edu")).isEmpty())
    }

    @Test
    fun `a domain is found in the sender's name when the app shows no address`() {
        val bare = email("com.google.android.gm", "noreply@amrita.edu", null, "Fee reminder")

        assertEquals(listOf("Fee reminder"), keptTexts(bare, listOf("amrita.edu")))
    }

    @Test
    fun `email is never a group, never mentions the user, and has no reply key`() {
        val kept = filter.capture(email("com.google.android.gm", "Prof. Meera", "meera@amrita.edu", "Hi Koushik"), listOf("amrita.edu"))
            .kept.single()

        assertFalse(kept.isGroup)
        assertNull(kept.replyKey)
    }

    // --- Sensitive text ---

    @Test
    fun `drops one-time codes, bank and UPI alerts and password-like text`() {
        val dropped = listOf(
            "Your OTP for login is 482913. Do not share it.",
            "482913 is your verification code",
            "Use code 7731 to sign in",
            "Rs.2,500.00 debited from A/c XX1234 on 12-Dec. Avl Bal Rs.10,000",
            "You have received Rs 500 via UPI from ravi@okaxis",
            "INR 1,200 credited to your account",
            "the wifi password is hostel@123",
            "try this one: Xy7\$kq!29",
            "my pin is 4321",
            "key sk_live_9a8b7c6d5e4f3g2h1i0j",
            "card 4111 1111 1111 1111 exp 12/29",
            "use 5500-0000-0000-0004 for the fee",
            "number is 4111111111111111",
        )
        val chat = whatsApp("Ravi", *dropped.map { msg("Ravi", it) }.toTypedArray())

        assertEquals(emptyList<String>(), keptTexts(chat, listOf("Ravi")))
    }

    @Test
    fun `keeps ordinary messages that only look a little like codes`() {
        val kept = listOf(
            "Assignment-3 due 19/12/2026",
            "Exam on 12 Dec, room 304",
            "Lab record submission by 5pm",
            "Fee last date is 20 Dec",
            "Pay the semester fee of Rs 45,000 by 20 Dec through net banking",
            "Call me at 10",
            "Call me on +91 98765 43210 before the exam on 20 Dec",
        )
        val chat = whatsApp("Ravi", *kept.map { msg("Ravi", it) }.toTypedArray())

        assertEquals(kept, keptTexts(chat, listOf("Ravi")))
    }

    // --- Dedupe ---

    @Test
    fun `a message reposted with the chat's history gets the same key, a new one a different key`() {
        val first = filter.capture(whatsApp("Ravi", msg("Ravi", "Coming?", 2)), listOf("Ravi")).kept
        val repost = filter.capture(whatsApp("Ravi", msg("Ravi", "Coming?", 2), msg("Ravi", "Hello??", 1)), listOf("Ravi")).kept

        assertEquals(first.single().key, repost[0].key)
        assertNotEquals(repost[0].key, repost[1].key)
    }

    @Test
    fun `the same words sent again later are a new message`() {
        val kept = filter.capture(whatsApp("Ravi", msg("Ravi", "ok", 5), msg("Ravi", "ok", 1)), listOf("Ravi")).kept

        assertEquals(2, kept.size)
        assertNotEquals(kept[0].key, kept[1].key)
    }

    @Test
    fun `a message repeated inside one notification is kept once`() {
        val kept = filter.capture(whatsApp("Ravi", msg("Ravi", "ok", 1), msg("Ravi", "ok", 1)), listOf("Ravi")).kept

        assertEquals(1, kept.size)
    }

    // --- Retention ---

    @Test
    fun `messages older than seven days are not kept`() {
        val old = PostedMessage("Ravi", "old news", now - 7 * day - minute)
        val recent = PostedMessage("Ravi", "still fresh", now - 7 * day + minute)

        assertEquals(listOf("still fresh"), keptTexts(whatsApp("Ravi", old, recent), listOf("Ravi")))
        assertEquals(now - 7 * day, filter.retentionCutoff())
    }

    // --- Group vs person, mentions ---

    @Test
    fun `marks group messages and person messages apart`() {
        val group = filter.capture(whatsApp("CSE-B", msg("Priya", "hi"), isGroup = true), listOf("CSE-B")).kept.single()
        val person = filter.capture(whatsApp("Ravi", msg("Ravi", "hi")), listOf("Ravi")).kept.single()

        assertTrue(group.isGroup)
        assertEquals("Priya", group.sender)
        assertFalse(person.isGroup)
    }

    @Test
    fun `notices when a message mentions the user by name`() {
        val names = listOf("Koushik Gopathi")
        val group = whatsApp(
            "CSE-B", msg("Priya", "@Koushik can you bring the charger", 3), msg("Priya", "koushik, you there?", 2),
            msg("Priya", "Koushikraj said hi", 1), isGroup = true, userNames = names,
        )

        assertEquals(listOf(true, true, false), filter.capture(group, listOf("CSE-B")).kept.map { it.mentionsUser })
    }

    @Test
    fun `names the user told Karen by voice count as mentions too`() {
        val group = whatsApp("CSE-B", msg("Priya", "KG can you bring the charger"), isGroup = true)

        assertTrue(filter.capture(group, listOf("CSE-B"), userNames = listOf("Koushik", "KG")).kept.single().mentionsUser)
    }

    @Test
    fun `nothing counts as a mention when the user's name is unknown`() {
        val group = whatsApp("CSE-B", msg("Priya", "@Koushik hi"), isGroup = true)

        assertFalse(filter.capture(group, listOf("CSE-B")).kept.single().mentionsUser)
    }

    // --- Chats seen and reply keys ---

    @Test
    fun `records the chat's name even when it is not chosen`() {
        assertEquals("Hostel B", filter.capture(whatsApp("Hostel B", msg("Ravi", "hi"), isGroup = true), emptyList()).chatSeen)
        assertEquals("Prof. Meera", filter.capture(email("com.google.android.gm", "Prof. Meera", null, "hi"), emptyList()).chatSeen)
        assertNull(filter.capture(whatsApp("Ravi", msg("Ravi", "hi")).copy(pkg = "com.instagram.android"), emptyList()).chatSeen)
        assertNull(filter.capture(whatsApp(null, msg("Ravi", "hi")), emptyList()).chatSeen)
    }

    @Test
    fun `records the person of a WhatsApp chat, but never a group, an email sender or the app itself`() {
        fun person(n: PostedNotification) = filter.capture(n, emptyList()).personSeen

        assertEquals("Nandan Sai", person(whatsApp("Nandan Sai", msg("Nandan Sai", "hi"))))
        assertEquals("Nandan Sai", person(whatsApp("Nandan Sai (2 messages)", msg("Nandan Sai", "hi"), msg(null, "ok"))))
        assertNull(person(whatsApp("Nandan", msg("Ravi", "hi"), isGroup = true)))
        assertNull(person(whatsApp("Nandan friends", msg("Ravi", "hi"))))
        assertNull(person(whatsApp("WhatsApp", msg("WhatsApp", "3 new messages")).copy(isConversation = false)))
        assertNull(person(email("com.google.android.gm", "Nandan Sai", null, "hi")))
        assertTrue(filter.capture(whatsApp("Nandan Sai", msg("Nandan Sai", "hi")), emptyList()).kept.isEmpty())
    }

    @Test
    fun `passes the notification's reply key on with WhatsApp messages`() {
        val kept = filter.capture(whatsApp("Ravi", msg("Ravi", "Coming?"), replyKey = "0|com.whatsapp|1|ravi"), listOf("Ravi")).kept

        assertEquals("0|com.whatsapp|1|ravi", kept.single().replyKey)
    }

    @Test
    fun `tells whether a stored chat is still chosen, for forgetting a chat that was dropped`() {
        assertTrue(filter.isChosen("CSE-B class 2026", null, listOf("CSE-B class 2026"), isEmail = false))
        assertFalse(filter.isChosen("CSE-B class 2026", null, listOf("CSE B"), isEmail = false))
        assertTrue(filter.isChosen("Prof. Meera", "meera@amrita.edu", listOf("amrita.edu"), isEmail = true))
        assertTrue(filter.isChosen("Prof. Meera", null, listOf("Meera"), isEmail = true))
        assertFalse(filter.isChosen("College memes", null, listOf("CSE B"), isEmail = false))
    }
}
