package com.koushik.anvi

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import com.koushik.anvi.messages.MessageWork
import com.koushik.anvi.messages.MessagesChannel
import com.koushik.anvi.messages.NotificationAccess
import com.koushik.anvi.screen.ScreenChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Karen's screen. Her brain (the Flutter engine running the assistant) is kept in a cache instead of
 * belonging to this window, so with background listening on she keeps listening after the app is
 * swiped away from Recents: the foreground service keeps the process alive, and reopening the app
 * reconnects to the same running Karen. Also receives things shared to Karen from other apps.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val ENGINE_ID = "karen"

        /** Decides whether her engine goes on without her window. */
        private val stayOn get() = StayOnService.stayOn

        /** The phone's own voice, for Karen's one engine. */
        private var voice: PhoneVoice? = null

        /** Karen's engine: the running one, or a new one. The assistant gesture starts it without her window. */
        fun engine(context: Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
            val app = context.applicationContext
            val engine = FlutterEngine(app)
            val messenger = engine.dartExecutor.binaryMessenger
            // before Dart starts, so that the long-press which started it reaches Dart
            ScreenChannel.attach(messenger, app)
            MessagesChannel.attach(messenger, app)
            StayOnService.attach(messenger, app)
            (voice ?: PhoneVoice(app).also { voice = it }).attach(messenger)
            // until her window opens and takes this channel over (configureFlutterEngine)
            MethodChannel(messenger, "karen/share").setMethodCallHandler { call, result ->
                when (call.method) {
                    "keepAlive" -> stayOn.listening = call.arguments == true
                    "takeShared" -> {}
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            }
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
            return engine
        }

        /** Karen finished what she stayed on for after her window was closed. Not in the middle of her own call. */
        fun closeEngine() {
            Handler(Looper.getMainLooper()).post {
                if (openWindow != null || stayOn.held || stayOn.keepsEngine) return@post
                val engine = FlutterEngineCache.getInstance().get(ENGINE_ID) ?: return@post
                FlutterEngineCache.getInstance().remove(ENGINE_ID)
                voice?.shutdown()
                engine.destroy()
                Log.i("KarenStayOn", "engine closed")
            }
        }

        /** Her window, until it is closed. A new one can open before Android has destroyed the old one. */
        private var openWindow: MainActivity? = null
    }

    private var channel: MethodChannel? = null
    private var pending: Map<String, Any?>? = null
    private var reusedEngine = false

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        reusedEngine = FlutterEngineCache.getInstance().get(ENGINE_ID) != null
        return engine(context)
    }

    override fun shouldDestroyEngineWithHost(): Boolean = openWindow === this && !stayOn.keepsEngine

    override fun onCreate(savedInstanceState: Bundle?) {
        openWindow = this
        stayOn.windowOpened()
        super.onCreate(savedInstanceState)
    }

    override fun onResume() {
        super.onResume()
        stayOn.windowInFront(true)
    }

    override fun onPause() {
        stayOn.windowInFront(false) // still visible: the last moment a service may be started
        super.onPause()
        // Swiped away from Recents, this can be the last call for minutes: Android stops and destroys the window when
        // it finds the time. Karen goes on without it, so she must know now that she is off screen (or she would
        // open the mic after her answer), and a new window must find her engine free.
        if (isFinishing && stayOn.keepsEngine) {
            detachFromFlutterEngine()
            closed()
        }
    }

    override fun onDestroy() {
        if (openWindow === this && !stayOn.keepsEngine) {
            FlutterEngineCache.getInstance().remove(ENGINE_ID)
            voice?.shutdown()
        }
        super.onDestroy()
        closed()
    }

    private fun closed() {
        if (openWindow !== this) return
        openWindow = null
        stayOn.windowClosed()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "karen/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeShared" -> {
                        result.success(pending)
                        pending = null
                    }
                    "keepAlive" -> {
                        stayOn.listening = call.arguments == true
                        result.success(null)
                    }
                    // these two ask the :messages process, off the main thread
                    "notificationStatus" -> MessageWork.run({ NotificationAccess.status(applicationContext) }) {
                        result.success(it.getOrDefault("not_started"))
                    }
                    "activeNotifications" -> MessageWork.run({ NotificationAccess.active(applicationContext) }) {
                        result.success(it.getOrNull())
                    }
                    "rebindNotifications" -> result.success(NotificationAccess.rebind(this))
                    "openNotificationAccess" -> result.success(NotificationAccess.openSettings(this))
                    else -> result.notImplemented()
                }
            }
        }
        MessagesChannel.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        ScreenChannel.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        val shared = readShare(intent)
        if (reusedEngine && shared != null) {
            channel?.invokeMethod("shared", shared) // Karen is already running: hand it over now
        } else {
            pending = shared
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val shared = readShare(intent) ?: return
        pending = null
        channel?.invokeMethod("shared", shared)
    }

    private fun readShare(intent: Intent?): Map<String, Any?>? {
        if (intent == null || (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) {
            return null
        }
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val uris = mutableListOf<Uri>()
        if (intent.action == Intent.ACTION_SEND) {
            streamExtra(intent)?.let { uris.add(it) }
        } else {
            streamListExtra(intent)?.let { uris.addAll(it) }
        }
        val files = uris.take(5).mapNotNull { copyToCache(it) }
        intent.action = null // don't handle the same share twice
        if (text.isNullOrBlank() && files.isEmpty()) return null
        return mapOf("text" to text, "subject" to subject, "files" to files)
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)

    private fun copyToCache(uri: Uri): Map<String, Any?>? = try {
        var name = "shared"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) name = c.getString(0)
        }
        val dir = File(cacheDir, "shared").apply { mkdirs() }
        val out = File(dir, name.replace(Regex("[\\\\/:*?\"<>|]"), "_"))
        contentResolver.openInputStream(uri)?.use { input -> out.outputStream().use { input.copyTo(it) } }
        mapOf("path" to out.absolutePath, "name" to name, "mime" to contentResolver.getType(uri))
    } catch (e: Exception) {
        null
    }
}
