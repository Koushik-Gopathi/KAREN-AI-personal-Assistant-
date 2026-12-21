package com.koushik.anvi.assist

import com.koushik.anvi.screen.ScreenPiece
import com.koushik.anvi.screen.ScreenResult
import com.koushik.anvi.screen.ScreenText

/** A view on the screen as Android hands it to the Phone's assistant, already read out of Android's objects. */
interface AssistView {
    /** Its text, or else its description. */
    val text: CharSequence?
    val password: Boolean

    /** Visible, and not kept from assistants by its app. */
    val shown: Boolean
    val children: Sequence<AssistView>
}

/**
 * The text Android hands to the Phone's assistant on a long-press, cleaned by the same rules as the screen
 * reader's (see [ScreenText]), so Karen can't tell which one read the screen. No Android types: it runs on a plain JVM.
 */
object AssistText {
    private const val MAX_VIEWS = 4000

    fun read(app: String, roots: List<AssistView>): ScreenResult {
        val pieces = mutableListOf<ScreenPiece>()
        val left = intArrayOf(MAX_VIEWS)
        roots.forEach { collect(it, pieces, left) }
        return ScreenText.clean(app, pieces)
    }

    private fun collect(view: AssistView, into: MutableList<ScreenPiece>, left: IntArray) {
        if (left[0]-- <= 0 || !view.shown) return
        val text = view.text
        if (!text.isNullOrBlank()) into.add(ScreenPiece(text.toString(), view.password))
        if (view.password) return
        view.children.forEach { collect(it, into, left) }
    }
}
