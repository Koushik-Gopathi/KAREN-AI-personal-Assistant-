package com.koushik.anvi

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * The `karen/voice` channel: the phone's own voice, for when the cloud voice fails.
 *
 * - `say({text, lang})`: reads it and answers when done. `lang` is a code such as te-IN, or empty for English.
 *   Error `no_voice` when the phone has no voice for that language; `failed` when the engine fails.
 * - `stop()`: stops reading (doesn't start the engine).
 * - `shutdown()`: lets the engine go. Dart sends it after a quiet spell.
 *
 * Android's voice engine is another app's process, and it stays in memory while Karen holds it: so it is
 * started by the first line, not when Karen starts.
 */
class PhoneVoice(context: Context) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ready = false
    private val queued = mutableListOf<() -> Unit>() // lines asked for while the engine starts
    private val reading = mutableMapOf<String, MethodChannel.Result>()
    private var next = 0

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "karen/voice").setMethodCallHandler { call, result ->
            when (call.method) {
                "say" -> say(call.argument<String>("text").orEmpty(), call.argument<String>("lang").orEmpty(), result)
                "stop" -> {
                    tts?.stop()
                    finishAll()
                    result.success(null)
                }
                "shutdown" -> {
                    shutdown()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun say(text: String, lang: String, result: MethodChannel.Result) {
        val line = {
            val engine = tts
            if (engine == null || !ready) {
                result.error("failed", "the phone's voice didn't start", null)
            } else {
                read(engine, text, lang, result)
            }
        }
        if (ready) {
            line()
            return
        }
        queued.add(line)
        if (tts == null) {
            var engine: TextToSpeech? = null
            engine = TextToSpeech(app) { status -> main.post { started(engine!!, status) } }
            tts = engine
        }
    }

    private fun started(engine: TextToSpeech, status: Int) {
        if (tts !== engine) { // let go before it finished starting
            engine.shutdown()
            return
        }
        ready = status == TextToSpeech.SUCCESS
        if (ready) {
            engine.setOnUtteranceProgressListener(progress)
        } else {
            engine.shutdown()
            tts = null
        }
        val lines = queued.toList()
        queued.clear()
        lines.forEach { it() }
    }

    private fun read(engine: TextToSpeech, text: String, lang: String, result: MethodChannel.Result) {
        val locale = if (lang.isEmpty()) Locale.US else Locale.forLanguageTag(lang)
        val available = engine.isLanguageAvailable(locale) >= TextToSpeech.LANG_AVAILABLE
        if (!available && lang.isNotEmpty()) {
            result.error("no_voice", "no voice for $lang", null)
            return
        }
        if (available) engine.setLanguage(locale)
        val id = "karen-${next++}"
        reading[id] = result
        if (engine.speak(text, TextToSpeech.QUEUE_ADD, null, id) != TextToSpeech.SUCCESS) {
            reading.remove(id)
            result.error("failed", "the phone's voice refused the line", null)
        }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String) {}

        override fun onDone(utteranceId: String) = finish(utteranceId, null)

        override fun onStop(utteranceId: String, interrupted: Boolean) = finish(utteranceId, null)

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String) = finish(utteranceId, "failed")

        override fun onError(utteranceId: String, errorCode: Int) = finish(utteranceId, "failed")
    }

    /** Answers Dart for one line, on the main thread (the engine reports on its own threads). */
    private fun finish(id: String, error: String?) {
        main.post {
            val result = reading.remove(id) ?: return@post
            if (error == null) result.success(null) else result.error(error, "the phone's voice failed", null)
        }
    }

    private fun finishAll() {
        val waiting = reading.values.toList()
        reading.clear()
        waiting.forEach { it.success(null) }
    }

    /** Lets the engine go; the next line starts it again. Also when Karen's engine closes. */
    fun shutdown() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ready = false
        finishAll()
        val lines = queued.toList()
        queued.clear()
        lines.forEach { it() } // each answers "didn't start"
    }
}
