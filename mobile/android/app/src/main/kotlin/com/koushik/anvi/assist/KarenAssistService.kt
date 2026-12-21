package com.koushik.anvi.assist

import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession

/**
 * What Android keeps running while the user has picked Karen as the Phone's assistant. It does nothing itself,
 * so it lives alone in the tiny `:assistant` process, without Flutter. Each use of the assistant gesture goes to
 * [AssistSessionService], in Karen's main process. Karen never picks herself: only the user can, in Android's
 * settings, and until then Android doesn't start this at all.
 */
class KarenAssistService : VoiceInteractionService() {
    override fun onReady() {
        super.onReady()
        // only the screen's text: Karen never asks Android for a picture of it
        setDisabledShowContext(VoiceInteractionSession.SHOW_WITH_SCREENSHOT)
    }
}
