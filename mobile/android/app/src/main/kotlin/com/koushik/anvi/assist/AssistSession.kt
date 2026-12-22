package com.koushik.anvi.assist

import android.app.assist.AssistContent
import android.app.assist.AssistStructure
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService
import android.text.InputType
import android.view.View
import com.koushik.anvi.screen.ScreenResult

/** Android binds this, in Karen's main process, for each use of the assistant gesture while she is the Phone's assistant. */
class AssistSessionService : VoiceInteractionSessionService() {
    override fun onNewSession(args: Bundle?): VoiceInteractionSession = AssistSession(this)
}

/**
 * One use of the assistant gesture. It has no window, so the app underneath stays usable while Karen listens and
 * thinks; her icon shows what she's doing, as after a tap on it. See [AssistPress].
 */
class AssistSession(context: Context) : VoiceInteractionSession(context) {
    override fun onCreate() {
        super.onCreate()
        setUiEnabled(false)
    }

    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        AssistPress.started(this, showFlags and SHOW_WITH_ASSIST != 0)
    }

    /** The text of the app on screen, when the user lets Android hand it over ("Use text from screen"). */
    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION") // Android 10 and later call it from the new one, for the app in front
    override fun onHandleAssist(data: Bundle?, structure: AssistStructure?, content: AssistContent?) {
        AssistPress.handed(structure?.let(::read))
    }

    override fun onHide() {
        AssistPress.hidden(this)
        super.onHide()
    }

    private fun read(structure: AssistStructure): ScreenResult? {
        val app = structure.activityComponent?.packageName ?: return null
        if (app == context.packageName) return null
        val roots = (0 until structure.windowNodeCount).mapNotNull { structure.getWindowNodeAt(it).rootViewNode?.let(::Node) }
        return AssistText.read(app, roots)
    }

    private class Node(private val view: AssistStructure.ViewNode) : AssistView {
        override val text: CharSequence? get() = view.text?.takeIf { it.isNotBlank() } ?: view.contentDescription
        override val password: Boolean
            get() = isPassword(view.inputType) || (Build.VERSION.SDK_INT >= 26 && (
                view.autofillHints?.any { it.contains("password", ignoreCase = true) } == true ||
                    view.htmlInfo?.attributes?.any { it.first == "type" && it.second == "password" } == true))
        override val shown: Boolean get() = view.visibility == View.VISIBLE && !view.isAssistBlocked
        override val children: Sequence<AssistView>
            get() = (0 until view.childCount).asSequence().mapNotNull { view.getChildAt(it)?.let(::Node) }

        private fun isPassword(type: Int) = (type and (InputType.TYPE_MASK_CLASS or InputType.TYPE_MASK_VARIATION)) in setOf(
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
            InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD,
        )
    }
}
