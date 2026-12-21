package com.whatsapp;

import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

/** Logs each reply sent from a notification: "FakeWhatsApp: reply to <chat>: <text>". */
public class Reply extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        Bundle results = RemoteInput.getResultsFromIntent(intent);
        CharSequence text = results == null ? null : results.getCharSequence("key_text_reply");
        Log.i("FakeWhatsApp", "reply to " + intent.getStringExtra("chat") + ": " + text);
    }
}
