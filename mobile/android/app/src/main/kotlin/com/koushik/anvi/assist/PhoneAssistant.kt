package com.koushik.anvi.assist

import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings

/** Which app is the Phone's assistant, and the settings page where the user picks it. Karen never picks herself. */
object PhoneAssistant {
    /** {available, karen, app}: whether the phone lets the user choose, whether Karen is it, and if not, which app. */
    fun state(context: Context): Map<String, Any?> {
        val holder = try {
            Settings.Secure.getString(context.contentResolver, "assistant")?.let(ComponentName::unflattenFromString)?.packageName
        } catch (e: Exception) {
            null // a phone that keeps it private
        }
        var available = true
        var karen = holder == context.packageName
        if (Build.VERSION.SDK_INT >= 29) {
            val roles = context.getSystemService(RoleManager::class.java)
            available = roles.isRoleAvailable(RoleManager.ROLE_ASSISTANT)
            karen = roles.isRoleHeld(RoleManager.ROLE_ASSISTANT)
        }
        return mapOf(
            "available" to available,
            "karen" to karen,
            "app" to if (karen || holder == null) null else label(context, holder),
        )
    }

    /** Opens the nearest page Android has: `assistant`, `default_apps` or `settings`; null when none opened. */
    fun open(context: Context): String? = listOf(
        "assistant" to Intent(Settings.ACTION_VOICE_INPUT_SETTINGS),
        "default_apps" to Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS),
        "settings" to Intent(Settings.ACTION_SETTINGS),
    ).firstOrNull { (_, page) ->
        try {
            context.startActivity(page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: Exception) {
            false
        }
    }?.first

    private fun label(context: Context, app: String): String = try {
        val pm = context.packageManager
        pm.getApplicationLabel(pm.getApplicationInfo(app, 0)).toString()
    } catch (e: Exception) {
        app
    }
}
