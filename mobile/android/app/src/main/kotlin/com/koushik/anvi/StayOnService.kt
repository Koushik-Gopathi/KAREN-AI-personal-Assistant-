package com.koushik.anvi

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps Karen running, without the microphone, while she finishes something after the user left. [StayOn] decides
 * when. Android has two types for what she does then: fetching the answer (`dataSync`, at most 6 hours a day) and
 * saying it (`mediaPlayback`). A `shortService` wouldn't do: it ends after 3 minutes, and Android 17 mutes it.
 *
 * The `karen/stay_on` channel: `hold({title, text})`, with the words for the notification, and `release()`. To Dart:
 * `problem`, with why Android didn't let her go on, for Diagnostics.
 */
class StayOnService : Service() {
    companion object {
        private const val TAG = "KarenStayOn"
        private const val CHANNEL = "karen_working"
        private const val ID = 8 // 7 is the listening service

        /** Long enough for any task; if one hangs, the phone may still sleep after this. */
        private const val AWAKE_MS = 30 * 60 * 1000L

        private var title = ""
        private var text = ""
        private var dart: MethodChannel? = null
        private var app: Context? = null

        val stayOn = StayOn(
            object : StayOn.Service {
                // startService, not startForegroundService: she is still visible, and if the work ends before the
                // service gets to run, it can be stopped without Android calling that a crash
                override fun start() {
                    val context = app ?: return
                    try {
                        context.startService(Intent(context, StayOnService::class.java)) ?: refused("no such service")
                    } catch (e: RuntimeException) {
                        refused(e)
                    }
                }

                override fun stop() {
                    app?.let { it.stopService(Intent(it, StayOnService::class.java)) }
                }
            },
            closeEngine = { MainActivity.closeEngine() },
        )

        fun attach(messenger: BinaryMessenger, context: Context) {
            app = context.applicationContext
            dart = MethodChannel(messenger, "karen/stay_on").also {
                it.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "hold" -> {
                            title = call.argument<String>("title").orEmpty()
                            text = call.argument<String>("text").orEmpty()
                            stayOn.hold()
                        }
                        "release" -> stayOn.release()
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                }
            }
        }

        private fun refused(why: Any) {
            Log.w(TAG, "refused: $why")
            stayOn.refused()
            dart?.invokeMethod("problem", "Android didn't let me go on off screen: $why")
        }
    }

    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            // Android 10 and later know service types; before that ServiceCompat leaves them out
            val types = if (Build.VERSION.SDK_INT >= 29) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            } else {
                0
            }
            ServiceCompat.startForeground(this, ID, notification(), types)
            // with the screen off the phone would sleep between two steps
            if (awake == null) {
                awake = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "karen:finishing").apply { acquire(AWAKE_MS) }
            }
            Log.i(TAG, "staying on")
        } catch (e: RuntimeException) {
            refused(e)
            stopSelf()
        }
        return START_NOT_STICKY // without Karen's engine there is nothing to finish
    }

    override fun onDestroy() {
        awake?.let { if (it.isHeld) it.release() }
        awake = null
        Log.i(TAG, "let go")
        super.onDestroy()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        refused("its time is up")
        stopSelf()
    }

    private fun notification() = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(applicationInfo.icon)
        .setContentTitle(title)
        .setContentText(text)
        .setOngoing(true)
        .setSilent(true)
        .setPriority(NotificationCompat.PRIORITY_LOW)
        // most answers are over before Android shows it
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_DEFERRED)
        .setContentIntent(
            PendingIntent.getActivity(this, 0, packageManager.getLaunchIntentForPackage(packageName), PendingIntent.FLAG_IMMUTABLE),
        )
        .also {
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Karen finishing your request", NotificationManager.IMPORTANCE_LOW)
                        .apply { description = "Shown while Karen finishes something after you leave her app" },
                )
            }
        }
        .build()
}
