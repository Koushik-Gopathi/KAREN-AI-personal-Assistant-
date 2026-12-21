package com.koushik.anvi.messages

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which of a chat notification's text boxes is its reply box. */
class ReplyKeysTest {
    @Test
    fun `WhatsApp's reply box and Android's own are reply boxes`() {
        assertTrue(ReplyKeys.isReply("android.intent.extra.text", wear = false))
        assertTrue(ReplyKeys.isReply("com.whatsapp.REPLY_TEXT", wear = false))
        assertTrue(ReplyKeys.isReply("key_text_reply", wear = false))
    }

    @Test
    fun `other boxes are not, and a missing name is not`() {
        assertFalse(ReplyKeys.isReply("search_query", wear = false))
        assertFalse(ReplyKeys.isReply("", wear = false))
        assertFalse(ReplyKeys.isReply(null, wear = false))
    }

    @Test
    fun `on the watch actions, any input box counts`() {
        assertTrue(ReplyKeys.isReply("voice_input", wear = true))
        assertFalse(ReplyKeys.isReply("voice_input", wear = false))
    }
}
