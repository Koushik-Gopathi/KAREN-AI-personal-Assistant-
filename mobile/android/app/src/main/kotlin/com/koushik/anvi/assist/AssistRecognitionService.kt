package com.koushik.anvi.assist

import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognitionService
import android.speech.SpeechRecognizer

/**
 * Android makes the Phone's assistant the phone's speech recognizer as well, for other apps' voice typing.
 * Karen doesn't do that herself: she hands each request to another recognizer on the phone, such as Google's.
 */
class AssistRecognitionService : RecognitionService() {
    private var other: SpeechRecognizer? = null

    override fun onStartListening(intent: Intent, listener: Callback) {
        other?.destroy()
        val target = otherRecognizer() ?: return tell { listener.error(SpeechRecognizer.ERROR_CLIENT) }
        other = SpeechRecognizer.createSpeechRecognizer(this, target).apply {
            setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) = tell { listener.readyForSpeech(params ?: Bundle()) }
                override fun onBeginningOfSpeech() = tell { listener.beginningOfSpeech() }
                override fun onRmsChanged(rmsdB: Float) = tell { listener.rmsChanged(rmsdB) }
                override fun onBufferReceived(buffer: ByteArray?) = tell { listener.bufferReceived(buffer ?: ByteArray(0)) }
                override fun onEndOfSpeech() = tell { listener.endOfSpeech() }
                override fun onError(error: Int) = tell { listener.error(error) }
                override fun onResults(results: Bundle?) = tell { listener.results(results ?: Bundle()) }
                override fun onPartialResults(partialResults: Bundle?) = tell { listener.partialResults(partialResults ?: Bundle()) }
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            startListening(intent)
        }
    }

    override fun onStopListening(listener: Callback) {
        other?.stopListening()
    }

    override fun onCancel(listener: Callback) {
        other?.cancel()
    }

    override fun onDestroy() {
        other?.destroy()
        other = null
        super.onDestroy()
    }

    private fun otherRecognizer(): ComponentName? =
        packageManager.queryIntentServices(Intent(SERVICE_INTERFACE), 0).map { it.serviceInfo }
            .firstOrNull { it.packageName != packageName }?.let { ComponentName(it.packageName, it.name) }

    private fun tell(call: () -> Unit) {
        try {
            call()
        } catch (e: Exception) {
            // the app that asked has gone
        }
    }
}
