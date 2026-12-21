package com.koushik.anvi.assist

import com.koushik.anvi.screen.ScreenResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AssistTextTest {
    private class View(
        override val text: String? = null,
        override val password: Boolean = false,
        override val shown: Boolean = true,
        vararg kids: View,
    ) : AssistView {
        override val children = kids.asSequence()
    }

    private fun page(vararg kids: View) = View(null, false, true, *kids)

    @Test
    fun `the text Android hands over is cleaned like the screen reader's, in reading order`() {
        val r = AssistText.read(
            "com.android.chrome",
            listOf(
                page(
                    View("Normalisation"),
                    page(View("Third normal form removes transitive dependencies."), View("482913 is your OTP for login")),
                    View("Password"),
                    View("hunter2", password = true),
                    View("Second normal form removes partial dependencies."),
                ),
            ),
        )
        assertEquals(
            ScreenResult("Normalisation\nThird normal form removes transitive dependencies.\nSecond normal form removes partial dependencies."),
            r,
        )
    }

    @Test
    fun `hidden views, and views kept from assistants, are left out with everything inside them`() {
        val r = AssistText.read("com.example.notes", listOf(page(View("Shown"), View(null, false, false, View("Inside a hidden view")))))
        assertEquals("Shown", r.text)
    }

    @Test
    fun `bank, UPI and password apps are refused, as by the screen reader`() {
        val r = AssistText.read("net.one97.paytm", listOf(page(View("Balance Rs 500"))))
        assertEquals(ScreenResult(problem = ScreenResult.PRIVATE), r)
    }

    @Test
    fun `a screen with no text says so`() {
        assertEquals(ScreenResult.EMPTY, AssistText.read("com.example.game", listOf(page(View(" ")))).problem)
        assertEquals(ScreenResult.EMPTY, AssistText.read("com.example.game", emptyList()).problem)
    }

    @Test
    fun `a long page is cut short and says so`() {
        val r = AssistText.read("com.example.reader", listOf(page(*Array(400) { View("Line $it of a long chapter about databases") })))
        assertNull(r.problem)
        assertEquals(true, r.cut)
    }
}
