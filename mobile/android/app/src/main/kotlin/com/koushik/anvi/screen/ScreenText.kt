package com.koushik.anvi.screen

import com.koushik.anvi.messages.SensitiveText

/** A piece of text on the screen, already read out of Android's objects. */
data class ScreenPiece(val text: String, val isPassword: Boolean = false)

/** What Karen may know about the screen: its [text] (cut short or not), or why there is none. */
data class ScreenResult(val text: String = "", val cut: Boolean = false, val problem: String? = null) {
    companion object {
        const val OFF = "off" // the user hasn't allowed reading the screen
        const val PRIVATE = "private" // a bank, UPI or password app, or a bank's website
        const val EMPTY = "empty" // no text: a photo, a video, a game
        const val LOCKED = "locked" // the phone is locked: nobody else may use Karen to see the screen
    }
}

/**
 * Cleans the text of the screen before anything else in Karen sees it: no bank, UPI or password apps, no
 * password boxes, and none of the lines [SensitiveText] knows. No Android types, so it runs on a plain JVM.
 */
object ScreenText {
    /** About 2,000 tokens. */
    const val MAX = 6000

    fun clean(app: String, pieces: List<ScreenPiece>): ScreenResult {
        if (isPrivateApp(app)) return ScreenResult(problem = ScreenResult.PRIVATE)
        val lines = pieces.filterNot { it.isPassword }.flatMap { it.text.split('\n') }
            .map { it.replace(SPACES, " ").trim() }.filter { it.isNotEmpty() }
        // the address bar is at the top or the bottom: Chrome lists it after the page
        if (app in BROWSERS && (lines.take(ADDRESS_LINES) + lines.takeLast(ADDRESS_LINES)).any(::isBankAddress)) {
            return ScreenResult(problem = ScreenResult.PRIVATE)
        }
        val kept = mutableListOf<String>()
        val seen = HashSet<String>()
        var length = 0
        var cut = false
        for ((i, line) in lines.withIndex()) {
            if (SensitiveText.matches(line)) continue
            // "Your OTP" in one box and the digits in the next
            if (CODE.matches(line) && listOf(i - 1, i + 1).any { it in lines.indices && SensitiveText.matches(lines[it]) }) continue
            // a button and its label say the same thing twice, and so do headers that stay while scrolling
            if (line == kept.lastOrNull() || (line.length > 20 && !seen.add(line))) continue
            if (length + line.length + 1 > MAX) {
                cut = true
                if (kept.isEmpty()) kept.add(line.take(MAX))
                break
            }
            kept.add(line)
            length += line.length + 1
        }
        if (kept.none { l -> l.any { it.isLetterOrDigit() } }) return ScreenResult(problem = ScreenResult.EMPTY)
        return ScreenResult(kept.joinToString("\n"), cut)
    }

    fun isPrivateApp(app: String): Boolean {
        val parts = app.lowercase().split('.', '_')
        return app in PRIVATE_APPS || parts.any { p -> PRIVATE_STARTS.any(p::startsWith) || PRIVATE_WORDS.any(p::contains) }
    }

    private fun isBankAddress(line: String): Boolean {
        val host = ADDRESS.find(line.lowercase())?.groupValues?.get(1) ?: return false
        return host.split('.', '-').any { p -> PRIVATE_STARTS.any(p::startsWith) || PRIVATE_WORDS.any(p::contains) }
    }

    private val SPACES = Regex("[\\s\\u00A0\\u200B-\\u200F\\uFEFF]+")
    private val CODE = Regex("[\\d -]{4,9}")
    private val ADDRESS = Regex("^(?:https?://)?((?:[a-z0-9-]+\\.)+[a-z]{2,})(?:[/:?#]\\S*)?$")
    private const val ADDRESS_LINES = 12
    private val PRIVATE_STARTS = listOf("upi", "sbi", "yono", "onlinesbi", "bhim")
    private val PRIVATE_WORDS = listOf(
        "bank", "wallet", "paytm", "phonepe", "paisa", "hdfc", "icici", "kotak", "idfc", "axisb", "mobikwik", "freecharge",
        "authenticator", "password", "lastpass", "bitwarden", "keepass", "dashlane", "enpass",
    )
    private val PRIVATE_APPS = setOf(
        "com.axis.mobile", "com.snapwork.hdfc", "com.dreamplug.androidapp", "com.msf.kbank.mobile", "com.paypal.android.p2pmobile",
        "com.google.android.apps.authenticator2", "com.azure.authenticator", "proton.android.pass",
    )
    private val BROWSERS = setOf(
        "com.android.chrome", "com.chrome.beta", "org.mozilla.firefox", "com.brave.browser", "com.microsoft.emmx",
        "com.opera.browser", "com.opera.mini.native", "com.sec.android.app.sbrowser", "com.vivo.browser", "com.duckduckgo.mobile.android",
    )
}
