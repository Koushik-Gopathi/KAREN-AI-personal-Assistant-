package com.koushik.anvi.screen

import android.accessibilityservice.AccessibilityService
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo

/**
 * Reads the text on the screen once, when [ScreenReadService] asks for a question the user just put to Karen.
 * It listens to no events and can't tap, type or swipe (see res/xml/screen_reader.xml). Android keeps it
 * running while it is allowed, so it lives in the small `:screen` process, without Flutter.
 */
class ScreenReaderService : AccessibilityService() {
    override fun onServiceConnected() {
        running = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    override fun onDestroy() {
        if (running === this) running = null
        super.onDestroy()
    }

    /** The cleaned text of the apps on screen: usually one, or two in split screen. */
    fun read(): ScreenResult {
        val roots = windows.filter { it.type == AccessibilityWindowInfo.TYPE_APPLICATION }
            .sortedByDescending { it.isFocused }.mapNotNull { it.root }
            .ifEmpty { listOfNotNull(rootInActiveWindow) }
            .filter { it.packageName != packageName }
        val results = roots.map { root ->
            val pieces = mutableListOf<ScreenPiece>()
            collect(root, pieces, intArrayOf(MAX_NODES))
            ScreenText.clean(root.packageName?.toString().orEmpty(), pieces)
        }
        val readable = results.filter { it.problem == null }
        if (readable.isEmpty()) {
            return results.firstOrNull { it.problem == ScreenResult.PRIVATE } ?: ScreenResult(problem = ScreenResult.EMPTY)
        }
        val text = readable.joinToString("\n\n") { it.text }
        return ScreenResult(text.take(ScreenText.MAX), readable.any { it.cut } || text.length > ScreenText.MAX)
    }

    private fun collect(node: AccessibilityNodeInfo, into: MutableList<ScreenPiece>, left: IntArray) {
        if (left[0]-- <= 0 || !node.isVisibleToUser) return
        val text = node.text?.takeIf { it.isNotBlank() } ?: node.contentDescription
        if (!text.isNullOrBlank()) into.add(ScreenPiece(text.toString(), node.isPassword))
        if (node.isPassword) return
        for (i in 0 until node.childCount) node.getChild(i)?.let { collect(it, into, left) }
    }

    companion object {
        private const val MAX_NODES = 4000

        /** The service while the user allows it, in this process. */
        @Volatile
        var running: ScreenReaderService? = null
            private set
    }
}
