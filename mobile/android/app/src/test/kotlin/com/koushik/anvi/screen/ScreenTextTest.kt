package com.koushik.anvi.screen

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenTextTest {
    private fun read(vararg lines: String, app: String = "com.example.reader") =
        ScreenText.clean(app, lines.map { ScreenPiece(it) })

    @Test
    fun `keeps the text in reading order`() {
        val r = read("Normalisation", "First normal form\nSecond normal form", "  Third \u00A0 normal form ")
        assertNull(r.problem)
        assertFalse(r.cut)
        assertEquals("Normalisation\nFirst normal form\nSecond normal form\nThird normal form", r.text)
    }

    @Test
    fun `password boxes are skipped`() {
        val r = ScreenText.clean("com.example", listOf(ScreenPiece("Sign in"), ScreenPiece("hunter2", isPassword = true)))
        assertEquals("Sign in", r.text)
    }

    @Test
    fun `codes, bank alerts and card numbers are dropped, and the rest stays`() {
        val r = read("Lab on Friday", "482913 is your OTP", "Rs 500 debited from a/c XX12", "4111 1111 1111 1111", "Bring the record")
        assertEquals("Lab on Friday\nBring the record", r.text)
    }

    @Test
    fun `a code in its own box next to its label is dropped, and other numbers stay`() {
        assertEquals("Welcome", read("Welcome", "Your verification code", "482 913").text)
        assertEquals("Founded in\n1994", read("Founded in", "1994").text)
    }

    @Test
    fun `bank, UPI and password apps are refused`() {
        for (app in listOf("com.phonepe.app", "net.one97.paytm", "com.google.android.apps.nbu.paisa.user", "in.org.npci.upiapp",
            "com.sbi.lotusintouch", "com.csam.icici.bank.imobile", "com.x8bit.bitwarden", "com.google.android.apps.authenticator2",
            "com.google.android.apps.walletnfcrel")) {
            val r = read("Balance", app = app)
            assertEquals(app, ScreenResult.PRIVATE, r.problem)
            assertEquals("", r.text)
        }
        for (app in listOf("com.cupid.app", "com.whatsapp", "com.android.chrome", "com.biology.notes")) {
            assertNull(app, read("Hello there", app = app).problem)
        }
    }

    @Test
    fun `a bank's website is refused, and a page that only mentions a bank is not`() {
        assertEquals(ScreenResult.PRIVATE, read("retail.onlinesbi.sbi", "Login", app = "com.android.chrome").problem)
        assertEquals(ScreenResult.PRIVATE, read("https://netbanking.hdfcbank.com/x", "Login", app = "com.android.chrome").problem)
        assertNull(read("en.wikipedia.org/wiki/Bank", "A bank is a financial institution", app = "com.android.chrome").problem)
    }

    @Test
    fun `a bank's website is refused when Chrome lists its address bar after a long page`() {
        val page = Array(40) { "Paragraph $it of the offers page" }
        assertEquals(ScreenResult.PRIVATE, read(*page, "Open the home page", "netbanking.hdfcbank.com/offers", app = "com.android.chrome").problem)
        assertNull(read(*page, "Open the home page", "en.wikipedia.org/wiki/Bank", app = "com.android.chrome").problem)
    }

    @Test
    fun `repeats are removed`() {
        assertEquals("Send\nThe quick brown fox jumps\nSend",
            read("Send", "Send", "The quick brown fox jumps", "Send", "The quick brown fox jumps").text)
    }

    @Test
    fun `long screens are cut at a line and say so`() {
        val r = read(*Array(400) { "Line number $it of a long page" })
        assertTrue(r.cut)
        assertTrue(r.text.length <= ScreenText.MAX)
        assertTrue(r.text.startsWith("Line number 0 of a long page\n"))
        assertTrue(r.text.endsWith("of a long page"))
        val one = read("word ".repeat(3000))
        assertTrue(one.cut)
        assertEquals(ScreenText.MAX, one.text.length)
    }

    @Test
    fun `a screen without words is empty`() {
        assertEquals(ScreenResult.EMPTY, read().problem)
        assertEquals(ScreenResult.EMPTY, read("•", " ", "—").problem)
    }

    @Test
    fun `Telugu and Hindi are text too`() {
        assertEquals("ఈ రోజు పరీక్ష\nआज परीक्षा", read("ఈ రోజు పరీక్ష", "आज परीक्षा").text)
    }
}
