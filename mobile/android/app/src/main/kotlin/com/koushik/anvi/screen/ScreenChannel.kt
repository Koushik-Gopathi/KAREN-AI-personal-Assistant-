package com.koushik.anvi.screen

import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.provider.Settings
import com.koushik.anvi.assist.AssistPress
import com.koushik.anvi.assist.PhoneAssistant
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The `karen/screen` channel: Karen's icon over other apps, and the text on the screen.
 *
 * - `status()` -> {supported, overlay, reading}: what the phone and the user allow
 * - `openSettings(page)`: "overlay", "reading" or "app" (for "Allow restricted settings")
 * - `show()` -> whether the icon is on screen; `hide()`; `state(mode, ready)`
 * - `inCall()`
 * - `read()` -> {text, cut} or {problem}: "off", "private", "empty" or "locked"
 * - `pressEnded()`: Karen is done with a use of the assistant gesture
 * - `assistant()` -> {available, karen, app}; `openAssistant()` -> the page that opened (see PhoneAssistant)
 *
 * To Dart: `icon` with "tapped", "readyTapped", "removed", or "pressed" for the assistant gesture.
 */
object ScreenChannel {
    private const val NAME = "karen/screen"
    private var icon: KarenIcon? = null
    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        // Karen's engine outlives her window, so the newest engine's channel gets the taps.
        channel = MethodChannel(messenger, NAME).also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(
                        mapOf(
                            "supported" to KarenIcon.supported,
                            "overlay" to Settings.canDrawOverlays(app),
                            "reading" to readingAllowed(app),
                        ),
                    )
                    "openSettings" -> result.success(openSettings(app, call.arguments as? String))
                    "show" -> result.success(KarenIcon.supported && iconFor(app).show())
                    "hide" -> {
                        if (KarenIcon.supported) icon?.hide()
                        result.success(null)
                    }
                    "state" -> {
                        if (KarenIcon.supported) {
                            iconFor(app).state(call.argument<String>("mode") ?: "waiting", call.argument<Boolean>("ready") == true)
                        }
                        result.success(null)
                    }
                    "inCall" -> result.success(app.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL)
                    "read" -> read(app) { r ->
                        result.success(if (r.problem != null) mapOf("problem" to r.problem) else mapOf("text" to r.text, "cut" to r.cut))
                    }
                    "pressEnded" -> {
                        AssistPress.ended()
                        result.success(null)
                    }
                    "assistant" -> result.success(PhoneAssistant.state(app))
                    "openAssistant" -> result.success(PhoneAssistant.open(app))
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Tells Dart what happened, as if on Karen's icon: "pressed" is the assistant gesture. */
    fun event(what: String) {
        channel?.invokeMethod("icon", what)
    }

    /**
     * Never from the lock screen. Then the text Android handed over with the assistant gesture, if it has any,
     * and otherwise the screen reader, if the user allows it.
     */
    private fun read(app: Context, done: (ScreenResult) -> Unit) {
        if (app.getSystemService(KeyguardManager::class.java).isKeyguardLocked) return done(ScreenResult(problem = ScreenResult.LOCKED))
        AssistPress.screen { handed ->
            when {
                handed != null && handed.problem != ScreenResult.EMPTY -> done(handed)
                readingAllowed(app) -> ScreenReadService.ask(app, done)
                else -> done(handed ?: ScreenResult(problem = ScreenResult.OFF))
            }
        }
    }

    private fun iconFor(app: Context): KarenIcon =
        icon ?: KarenIcon(app) { what -> channel?.invokeMethod("icon", what) }.also { icon = it }

    private fun readingAllowed(app: Context): Boolean {
        if (Settings.Secure.getInt(app.contentResolver, Settings.Secure.ACCESSIBILITY_ENABLED, 0) != 1) return false
        val reader = ComponentName(app, ScreenReaderService::class.java)
        val allowed = Settings.Secure.getString(app.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return allowed.split(':').any { ComponentName.unflattenFromString(it) == reader }
    }

    private fun openSettings(app: Context, page: String?): Boolean {
        val karen = Uri.parse("package:${app.packageName}")
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, karen)
        val pages = when (page) {
            "overlay" -> listOf(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, karen), details)
            "reading" -> listOf(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS), details)
            else -> listOf(details)
        }
        return pages.any {
            try {
                app.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (e: Exception) {
                false
            }
        }
    }
}
