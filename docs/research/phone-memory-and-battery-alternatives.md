# Karen on a 4–6 GB phone: other ways to use less memory and battery

Research for ticket #16 (child of map #6). The owner's question: "Are these the only best fixes? Find others. Most phones have 4–6 GB RAM; the phone becomes slow if Karen uses most memory. Try to use less memory; find other optimal alternatives."

This builds on `docs/research/phone-performance-and-battery.md` (branch `research/phone-performance-battery`) and doesn't repeat it. That note's three main fixes are taken as given:

1. detect "Karen" on the phone, so sound is uploaded only after she hears her name;
2. background listening off by default, with a quick way to turn it on;
3. stop holding the Wi-Fi lock and the CPU wake lock.

That note also already covers auto-sleep after an idle conversation, backing off in Battery Saver, calming the orb while asleep, FLAC uploads, and filtering notifications natively. Those aren't repeated here either. The WhatsApp capture design is in `docs/research/whatsapp-notifications.md` (#13), and the Phase 1 workflow is in `docs/research/phase1-workflow-efficiency.md`.

Researched 2026-12-15. Code facts are from commit `bbdcd8e`. Plugin facts are from the exact versions in `mobile/pubspec.lock`, read from the local pub cache. Flutter engine facts are from the installed SDK (`C:\Users\gkous\Desktop\flutter\flutter`, engine `e4b8dca3`). Platform facts are from developer.android.com and the other primary sources linked inline.

**No RAM or battery figures were measured.** Neither Flutter nor Android publishes an MB figure for an idle Flutter engine, an idle Google TTS engine, or an always-open microphone. Any number below is either quoted from a source or worked out from constants in Karen's code, and is labelled that way. [How to measure on your own phone](#how-to-measure-on-your-own-phone) gives exact steps.

## Answer

**"Karen uses a lot of memory" is mostly about which *state* her process is in, not only how many MB it holds.**

- Android keeps a list of **cached** processes, meaning apps you left recently. When RAM runs short it kills those first, and it can compress them while they sit there.
- A process that holds a foreground service, or that the system binds to, isn't cached. Its RAM stays reserved, so *other* apps get killed and cold-start more often. That is the "phone feels slow" effect on a 4–6 GB phone.

Today, three things keep Karen's process out of the cached state:

1. The microphone foreground service, while background listening is on.
2. **The notification listener**, whenever notification access is granted. The system keeps an enabled listener permanently bound, so the whole process, Flutter engine included, stays protected even with background listening **off**.
3. A cached Flutter engine, plus a Dart VM that by default never shuts down.

Karen also pins **a second app**. `flutter_tts` binds Android's text-to-speech engine (for example Google TTS) the moment Karen's engine starts, with a binding that passes on Karen's priority. So that engine's process stays protected all day, even though Karen only uses it for Telugu/Hindi without a Sarvam key.

**Top memory fixes, best first:**

1. Move background listening into a small **native Kotlin process with no Flutter**, so the Flutter process can be cached whenever Karen isn't on screen. Large effort, biggest effect.
2. Move notification capture into its own small process too. This is the native design #13 already recommends.
3. **Drop `flutter_tts`.** Create Android's `TextToSpeech` only when a Telugu/Hindi line needs it, and shut it down after about 30 s idle.
4. Small fixes in today's code:
   - keep only text in the 60-item notification cache (today it holds icon PNGs and up to 200 KB pictures per item);
   - let the Dart VM shut down when the engine is destroyed (`LeakVM=false`);
   - build WAV files without a `List<int>` spread.

**Other battery fixes beyond the three:**

- Turn off echo cancellation, noise suppression and auto-gain while asleep.
- Gate the wake-word engine with an on-device voice detector (Silero VAD).
- Upload Opus instead of WAV (about 13–16× less data per clip).
- Add "listen only when the screen is on, when charging, or outside quiet hours" modes.
- Become the phone's **digital assistant app**. A long-press then summons Karen with no microphone open at all, and a microphone service can be started from the background.
- Use on-device speech-to-text for English turns where the phone supports it.

**Wake-word engine:** **sherpa-onnx keyword spotting** (Apache-2.0 code), behind Silero VAD (MIT).

- It is open-vocabulary: "KAREN" is given as text, with no training.
- It has an Android/Kotlin API and a Flutter package.
- The English int8 model is about 5 MB on disk.
- Caveat: the model's own licence isn't stated on its docs page, so check it before building on it.

**openWakeWord** is the runner-up. You train a "Karen" model in about an hour. Its pretrained models are CC BY-NC-SA, which is fine for a personal app, but there is no official Android build.

The others don't fit:

- **Porcupine** has no personal or free plan.
- **Vosk** needs about 300 MB of RAM.
- **micro_speech** only knows "yes" and "no" unless you record your own data.
- **Snowboy** is discontinued.

The [ranked list](#ranked-list-memory-and-battery-together) is below.

## What holds memory while Karen idles

| What | Where in code | Size / behaviour | Verdict |
|---|---|---|---|
| Flutter engine: Dart VM, Karen's isolate, GPU/raster threads, image-decode thread | `MainActivity.kt:37-53` caches the engine in `FlutterEngineCache`. It is kept after swipe-away while `keepAlive` (background listening) is true | Flutter: "The Dart VM never shuts down after it's started". Each engine has an isolate plus helper threads "for offloading GPU handling and another for image decoding" ([Flutter: load sequence, performance, and memory](https://docs.flutter.dev/add-to-app/performance)). No MB figure is published. Extra engines in a `FlutterEngineGroup` cost "~180kB" each; the first costs the full amount ([Multiple Flutters](https://docs.flutter.dev/add-to-app/multiple-flutters)) | **The big one.** Measure it |
| Dart VM after the engine is destroyed | Engine `FlutterLoader.java:455-456, 539-543` passes `--leak-vm=true` unless the manifest meta-data `io.flutter.embedding.android.LeakVM` is `false`. `common/settings.h:270-278`: with the leak on, "There is no way to shut down the VM" ([flutter/flutter#95903](https://github.com/flutter/flutter/issues/95903) added the switch) | Even with background listening off, a swiped-away Karen keeps the VM in her process until Android kills it | Quick fix (below) |
| Dart heap ceiling | `FlutterLoader.java:393-403`: if `io.flutter.embedding.android.OldGenHeapSize` isn't set, the old-generation cap is **half of total RAM** | A ceiling, not typical use. The Dart heap is allowed to grow very large before it is forced to collect | Optional guard rail |
| `flutter_tts` | `voice.dart:303` creates `FlutterTts()`. The plugin's `onAttachedToEngine` calls `new TextToSpeech(context, …)` at **engine start** (`FlutterTtsPlugin.kt:68-80`), whether or not Karen ever speaks Telugu/Hindi | `TextToSpeech` "will also initialize the associated TextToSpeech engine if it isn't already running" ([TextToSpeech](https://developer.android.com/reference/android/speech/tts/TextToSpeech)). For normal apps it binds with `Context.BIND_AUTO_CREATE` ([AOSP TextToSpeech.java](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/core/java/android/speech/tts/TextToSpeech.java)). That flag passes the client's priority to the server process ([Service bindings](https://developer.android.com/topic/performance/memory/guide/service-bindings)) | **Pins another app's process all day.** Quick fix |
| Other 20 plugins | All are registered when the engine starts (`FlutterEngine(context)` registers plugins automatically) | Checked in each plugin's `onAttachedToEngine`: `mobile_scanner` only stores the binding (the camera starts only when scanning), and `image_picker`, `installed_apps`, `manage_calendar_events`, `battery_plus` and `flutter_foreground_task` only create channels/handlers. `torch_light` looks up a camera ID. `audioplayers` creates a `SoundPoolManager` object | Small. **Lazy-loading plugins would save little** (see "Not worth it") |
| Two `AudioPlayer`s (`voice.dart:302`, `sounds.dart:45`) | audioplayers' default `ReleaseMode.release` "Releases all resources", noting "In Android, the media player is quite resource-intensive" (`release_mode.dart:5-14`). `WrappedPlayer.onCompletion` stops/releases after each clip | Not held while idle | Fine |
| Recorder (`record`) | Only open while the mic is listening | Lead-in buffer about 16 KB (`voice.dart:220-226`). An awake take is up to 25 s × 32 KB/s = **800 KB**, plus an 800 KB copy (`voice.dart:247-256`) | Fine, but see WAV building |
| WAV building | `voice.dart:287` and `sounds.dart:99`: `Uint8List.fromList([...header, ...pcm])` | The spread builds a growable `List<int>` with one element per byte, then copies it. Dart's docs say typed lists are "considerably more space- and time-efficient than the default List" for long lists ([Uint8List](https://api.dart.dev/dart-typed_data/Uint8List-class.html)). *Estimate:* several bytes per element, so a 25 s take makes a multi-MB temporary spike and extra garbage collection | Quick fix |
| Recent notifications | `phone_skills.dart:168-178` keeps the last 60 `ServiceNotificationEvent`s | Each event carries the app icon as a **lossless PNG**, the large icon, and possibly a JPEG picture of up to **200 KB** (plugin `NotificationListener.java:138-217`). *Upper bound from the code:* pictures alone, 60 × 200 KB ≈ 12 MB; icons add more. The typical figure depends on your notifications | Quick fix |
| Chat history | `store.dart:43, 199-205`: `history` grows by one entry per exchange, and is cut to 300 **only when writing the file** (`store.dart:86`). Every exchange rewrites the whole JSON | Small (KBs per entry), but it grows without limit during a long session | Tiny fix |
| Brain history | `brain.dart:62`, `_maxHistory = 16` | Small | Fine |
| Filler-audio cache | `assistant.dart:351-353`, three short MP3s | Small (size depends on Deepgram's MP3 bitrate; not checked) | Fine |
| Sound cues | `sounds.dart:33`, five synthesized WAVs | *Computed:* 22,050 Hz × 2 bytes × about 0.08–0.35 s each ≈ **60 KB total** | Fine |
| Orb | `orb.dart`, about 690 points plus edges | Small data. Frames stop when the app is hidden (previous note) | Fine |

## Why process state matters more than raw MB

- **Ranking.** A process with a foreground service is a *visible* process, and visible processes "aren't killed unless doing so is required to keep all foreground processes running". Cached processes are the ones Android kills freely. If process A binds to a service in process B with `BIND_AUTO_CREATE`, "process B's classification is always at least as important as process A's" ([Processes and app lifecycle](https://developer.android.com/guide/components/activities/process-lifecycle)).
- **Services are expensive.** Leaving unnecessary services running is "one of the worst memory-management mistakes an Android app can make". The RAM a service uses "remains unavailable for other processes", which "reduces the number of cached processes … making app switching less efficient" ([Manage your app's memory](https://developer.android.com/topic/performance/memory/manage-app-memory)).
- **Karen's exact pattern is a documented anti-pattern.** It is called "Co-locating a bound service with a memory-intensive UI". The example given is "a `NotificationListenerService` … in the same process as your main `Activity`": the process "doesn't drop to `CACHED`". The consequences:
  - "No background memory compaction": the system "only compacts processes after they enter the `CACHED` state".
  - No trim callbacks: while a binding holds the process up, "the system doesn't deliver `TRIM_MEMORY_UI_HIDDEN` or … `TRIM_MEMORY_BACKGROUND`".
  - The remedy offered: "move the always-bound service into a separate, lightweight process by using the `android:process` manifest attribute" ([Service bindings](https://developer.android.com/topic/performance/memory/guide/service-bindings)).
- **The system really does keep notification listeners bound.** Same page: "If the system unbound from a notification listener, that app's process would likely drop into the cached state", so it keeps the binding. Karen's manifest declares the plugin's listener in the main process (`AndroidManifest.xml:66-74`).
- **Trim callbacks barely help Karen.** Android 14+ only delivers `TRIM_MEMORY_UI_HIDDEN` and `TRIM_MEMORY_BACKGROUND`, and "active foreground services prevent `TRIM_MEMORY_BACKGROUND` from firing" ([Manage your app's memory](https://developer.android.com/topic/performance/memory/manage-app-memory)). Flutter forwards `onTrimMemory` only from the Activity (`FlutterActivityAndFragmentDelegate.java:1030-1043`). It sends Dart a memory-pressure warning only at `TRIM_MEMORY_RUNNING_LOW` or above, which newer Android no longer sends. After a swipe-away there is no Activity at all. So the release should be done in Karen's own lifecycle code (`AppLifecycleState.hidden/paused`), not by waiting for `onTrimMemory`.
- **`isLowRamDevice()` won't help on 4–6 GB phones.** It "generally means something with 1GB or less of RAM" ([ActivityManager](https://developer.android.com/reference/android/app/ActivityManager#isLowRamDevice())). To adapt behaviour on 4 GB phones, read `ActivityManager.MemoryInfo.totalMem`, plus `lowMemory` and `threshold`, from `getMemoryInfo()` ([same page](https://developer.android.com/reference/android/app/ActivityManager#getMemoryInfo(android.app.ActivityManager.MemoryInfo))). `getMemoryClass()` is the Java-heap limit, which says little about a Flutter app whose memory is mostly native.
- **Android 17 adds per-app memory limits** "based on the device's total RAM". A kill shows up as `ApplicationExitInfo` `REASON_MEMORY_LIMITER` on 17 QPR2, or as `"MemoryLimiter:AnonSwap"` in the description on 17.0/17.1 ([Android 17 behavior changes](https://developer.android.com/about/versions/17/behavior-changes-all)). From 17 QPR2, apps can declare a `<memory-budget>` per process state; over budget, the system reclaims memory instead of killing. Google's own example gives a background audio engine a 64 MB "perceptible" budget ([App memory budgets](https://developer.android.com/topic/performance/memory/app-memory-budgets)). That example is an illustration, not a measurement.

## Memory fixes

### Quick wins in today's code

**M1. Drop `flutter_tts`; create `TextToSpeech` only when needed** (`voice.dart:303, 337-347`, `pubspec.yaml`)

- Today the plugin binds the system TTS engine at engine start and holds it until the engine dies (`FlutterTtsPlugin.kt:68-85`). Dart can't stop that, because the plugin is registered automatically. The only fix is to remove the dependency.
- Add about 40 lines of Kotlin on the existing `karen/share` channel: build `TextToSpeech` on the first `SayText`, speak, and call `shutdown()` after about 30 s with nothing queued.
- Android's guidance for long-lived bindings: "implement an idle timeout that calls `unbindService()` after a period of inactivity … (for example, 5 to 30 seconds)" ([Service bindings](https://developer.android.com/topic/performance/memory/guide/service-bindings)). `shutdown()` "Releases the resources used by the TextToSpeech engine" ([TextToSpeech](https://developer.android.com/reference/android/speech/tts/TextToSpeech#shutdown())).
- Effect: the TTS engine's process can drop back to cached. Measure it with `dumpsys meminfo com.google.android.tts` (or whichever engine the phone uses).
- Trade-off: the first Telugu/Hindi phone-voice line takes a little longer while the engine starts. With a Sarvam key it never runs.

**M2. Keep only text in the notification cache** (`phone_skills.dart:168-178`)

- Store `(packageName, title, content, time)` records instead of whole `ServiceNotificationEvent`s, so the PNG icons and pictures are freed at once.
- `readNotifications` only uses those four fields (`phone_skills.dart:230-238`).
- Effect: up to several MB, depending on traffic.
- Trade-off: none. The plugin still encodes icons on every event until native capture replaces it (R2).

**M3. Let the Dart VM shut down** (`AndroidManifest.xml`)

- Add `<meta-data android:name="io.flutter.embedding.android.LeakVM" android:value="false"/>` under `<application>`.
- With background listening off, the engine is already destroyed on swipe-away (`MainActivity.kt:48-53`). The VM then goes too, instead of being leaked for the life of the process (engine `settings.h:270-278`).
- Trade-off: the next open starts the VM from cold, which is a slower first frame. The size of that delay isn't published, so time it.
- No effect while the cached engine is kept alive (background listening on).

**M4. Build WAVs with typed data** (`voice.dart:266-288`, `sounds.dart:97-99`)

- Allocate `Uint8List(44 + pcm.length)` and use `setRange`, or use `BytesBuilder(copy: false)`, instead of `[...header, ...pcm]`.
- Effect: removes a multi-MB temporary on every long utterance (an estimate, see the table).
- It also cuts garbage collection. Android notes that many GC events in a short time "can quickly drain the battery" ([Manage your app's memory: avoid memory churn](https://developer.android.com/topic/performance/memory/manage-app-memory#churn)).
- Trade-off: none.

**M5. Release on hide, trim history in memory** (`main.dart:331-333`, `store.dart:199-205`)

- On `AppLifecycleState.hidden`:
  - clear `_fillerCache` and `Sounds._cache`;
  - call `PaintingBinding.instance.imageCache.clear()`. Karen shows few images today, but `handleMemoryPressure` clears that cache only on pressure (`painting/binding.dart:158-161`), and pressure never arrives in the background.
- In `logExchange`, drop entries beyond 300 straight away.
- Effect: small (tens to hundreds of KB). Do it for hygiene.

**M6. Optional: cap the Dart heap** (`AndroidManifest.xml`)

- Set `io.flutter.embedding.android.OldGenHeapSize` (in MB). Today the cap is half of RAM (`FlutterLoader.java:393-403`).
- Use it as a safety ceiling against a leak, not as a saving.
- Trade-off: if Karen ever needs more, she crashes out of memory. Pick a value well above the measured peak, for example 2–3× the Dart heap that DevTools shows during a long conversation.

### Not worth it, or already done

- **Lazy-loading heavy plugins (camera, scanner).** At engine start they only register channels (see the table).
  - On Android, Dart `deferred` imports don't stop native plugin registration.
  - Flutter's Android deferred components rely on Play Feature Delivery, which doesn't apply to a sideloaded APK.
  - Real RAM only arrives when the camera opens, and it is released when the scanner screen closes.
- **Release-build settings: be precise about APK size versus RAM.**
  - **R8 and `shrinkResources` are already on** for every Flutter release build. Flutter's Gradle plugin sets `isMinifyEnabled = true` and `isShrinkResources = true` (`flutter_tools/gradle/src/main/kotlin/FlutterPlugin.kt:262-268`). Flutter's docs: "Code shrinking is always enabled in release builds" ([Build and release an Android app](https://docs.flutter.dev/deployment/android)).
  - R8 does lower runtime RAM for Java/Kotlin code ("Loading less compiled bytecode … decreases the app's overall baseline memory footprint"; [Manage your app's memory](https://developer.android.com/topic/performance/memory/manage-app-memory)). Karen already gets that.
  - **`--split-per-abi`** only shrinks the **download/APK**. `build_android.bat` builds a fat APK. "At installation time, the package manager unpacks only the most appropriate machine code for the target device" ([ABIs](https://developer.android.com/ndk/guides/abis)), so RAM is unchanged.
  - **`--split-debug-info` / `--obfuscate`**: "can dramatically reduce code size" ([App size](https://docs.flutter.dev/perf/app-size)). This is APK size; any RAM effect isn't documented.
  - Compiled code and the AOT snapshot are mostly file-backed *clean* pages, which "can be paged out if not used for a while". *Private dirty* memory (heaps) is what can't be released ([dumpsys meminfo](https://developer.android.com/tools/dumpsys#meminfo)).
  - Karen is already built with `flutter build apk --release` (`build_android.bat`). Never judge memory on a `flutter run` debug build: it is "not representative" ([App size](https://docs.flutter.dev/perf/app-size)).
- **Switching Impeller off** (`io.flutter.embedding.android.EnableImpeller=false`). Impeller is the default on API 29+ ([Impeller](https://docs.flutter.dev/perf/impeller)). The page makes no memory claim, so this is an experiment only: compare the `Graphics`/`GL mtrack` rows before and after.

### Bigger redesigns

**R1. A native listening process, with Flutter only when needed** (largest effect, large effort)

- Run background listening as a Kotlin foreground service (type `microphone`) declared with `android:process=":listen"`. It holds only:
  - `AudioRecord`;
  - a voice detector (Silero VAD);
  - the wake-word engine (sherpa-onnx keyword spotting);
  - its notification.
- **No Flutter engine, Dart VM or plugins load in that process.**
- When "Karen" is heard, it launches `MainActivity`. Karen already asks for the overlay permission (`screens.dart:240-243`), and "The app has the `SYSTEM_ALERT_WINDOW` permission granted by the user" is an allowed exception for background activity starts ([Background activity starts](https://developer.android.com/guide/components/activities/background-starts)). It hands over the short audio clip after the wake word.
- The conversation runs in the Flutter process as today. After auto-sleep, the activity finishes. With M3 the engine and VM are freed, and the main process becomes **cached**, where Android can compress or kill it.
- Android recommends this exact split for assistants: the always-running voice service "should be kept as lightweight as possible. Heavy-weight operations (including showing UI) should be implemented in the associated `VoiceInteractionSessionService` … and that service should run in a separate process from this one" ([VoiceInteractionService](https://developer.android.com/reference/android/service/voice/VoiceInteractionService)).
- Also delete the `FlutterEngineCache`/`keepAlive` logic (`MainActivity.kt:24-53`, `background.dart:52-58`).
- Trade-offs:
  - Two processes each carry their own runtime overhead.
  - Wake-to-listening latency grows by a Flutter cold start, which isn't published, so measure it. Pre-warming the engine would bring back the memory cost.
  - The lock screen needs `setShowWhenLocked`/`setTurnScreenOn` on the activity.
  - The service, the audio session and the hand-over are new native code to maintain.

**R2. Native notification capture in its own process** (high effect, medium effort)

- #13 already recommends a Kotlin listener that filters and writes to SQLite. Declare it with `android:process=":capture"`, so the system's permanent binding pins only a tiny process and not Flutter ([Service bindings: remedy](https://developer.android.com/topic/performance/memory/guide/service-bindings)).
- Catch: the `notification_listener_service` plugin can't simply move. Its `getActiveNotifications` reads a static `NotificationListener.getInstance()` (`NotificationListenerServicePlugin.java:128-129`), which is `null` from another process.
- So, for the move, replace the plugin's listener entirely. Dart then reads captured messages from the database, or through a `ContentProvider`/the `karen/share` channel.
- Trade-off: this supersedes #13's "extend the plugin's listener" variant, and the whole `read_notifications` path becomes native.

**R3. Become the phone's digital assistant app** (removes the always-open mic for some users; medium–large effort)

- Implement a minimal `VoiceInteractionService`, or at least an activity for `android.intent.action.ASSIST`. The user then picks Karen under Settings > Apps > Default apps > Digital assistant app.
- Apps can't ask for this role in a dialog. The assistant role is `requestable="false"` in the Permission module's `roles.xml`, and it qualifies via a `VoiceInteractionService` or an `ASSIST` activity ([roles.xml](https://android.googlesource.com/platform/packages/modules/Permission/+/refs/heads/main/PermissionController/res/xml/roles.xml), [RoleManager.ROLE_ASSISTANT](https://developer.android.com/reference/android/app/role/RoleManager#ROLE_ASSISTANT)).
- What it gives:
  1. **The assistant gesture** (long-press home/power, depending on the phone) opens Karen with **no microphone running beforehand**: zero idle cost.
  2. A `microphone` foreground service may be started from the background: "The service starts by an app which provides the `VoiceInteractionService`" is a while-in-use exemption ([FGS background-start restrictions](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start#wiu-restrictions-exemptions)). This makes schedules such as "resume listening at 7 AM" possible.
  3. The system keeps the selected service "always running" (same page as R1).
- What it doesn't give: the **hardware (DSP) hotword path**.
  - `AlwaysOnHotwordDetector` has no public reference page (it returns 404).
  - `createAlwaysOnHotwordDetector`/`createHotwordDetector` aren't in `VoiceInteractionService`'s public method list ([VoiceInteractionService](https://developer.android.com/reference/android/service/voice/VoiceInteractionService)).
  - So a normal app still runs its wake word on the CPU.
- Trade-offs:
  - Karen replaces Google Assistant/Gemini on the gesture.
  - The always-bound service is itself a memory cost. Keep it tiny and in its own process (R1).

**R4. Later: declare a memory budget** (Android 17 QPR2+ only)

- `<memory-budget android:maxMb="…" android:state="perceptible"/>` for the `:listen` process makes the system reclaim memory instead of letting it grow ([App memory budgets](https://developer.android.com/topic/performance/memory/app-memory-budgets)).
- Only worth doing after R1, once the working set has been measured.

## Battery: other fixes beyond the three

**B1. Turn off the audio effects while asleep** (`voice.dart:176-185`)

- `echoCancel`, `noiseSuppress` and `autoGain` are only needed while Karen speaks (barge-in). While asleep, start the stream without them and restart it with them on when she wakes.
- No source gives their power cost, so this is an experiment. Test wake accuracy too, because the wake engine may like or dislike auto-gain.

**B2. Gate the wake word with an on-device voice detector**

- Silero VAD: MIT licence. "One audio chunk (30+ ms) takes less than 1ms to be processed on a single CPU thread". The model is "around two megabytes" ([silero-vad](https://github.com/snakers4/silero-vad)).
- Run the wake-word engine only on chunks the VAD marks as speech.
- It also rejects TV music and fans better than today's RMS threshold (`voice.dart:228-238`), so the second-stage cloud check (fix 1) runs less often.
- The sherpa-onnx Flutter package lists both VAD and keyword spotting ([pub.dev: sherpa_onnx](https://pub.dev/packages/sherpa_onnx)).

**B3. Fewer, larger audio hops**

- Today every chunk goes native reader thread → Android main thread → Dart (previous note).
- In R1 the native service reads fixed frames on its own thread, for example the 80 ms openWakeWord uses, or the KWS chunk size. Nothing then wakes the main thread or a Dart isolate while idle.
- Cost isn't published; measure CPU in batterystats.

**B4. Opus instead of WAV for every upload** (wake checks *and* conversation turns, `voice.dart:61-95`)

- Android has an Opus **encoder from Android 10** and an Ogg muxer ([Supported media formats](https://developer.android.com/media/platform/supported-formats)). Opus's recommended "sweet spot" is "16-20 kbit/s for WB speech" ([RFC 6716 §2.1.1](https://www.rfc-editor.org/rfc/rfc6716#section-2.1.1)). Today's 16 kHz PCM is 256 kbit/s.
- *Arithmetic:* 13–16× fewer bytes, so a shorter radio-on time per upload. The number of uploads stays the same.
- Deepgram accepts Opus ([supported formats](https://developers.deepgram.com/docs/supported-audio-formats)).
- Trade-off: a `MediaCodec` encode step, which is native code, and a possible small accuracy change.

**B5. "Listen only when" modes**

- Choose any of:
  - while the screen is on;
  - while charging;
  - never in quiet hours (for example 11 PM–7 AM).
- These cut hours of microphone time per day.
- How:
  - `ACTION_SCREEN_OFF`/`ON` and `ACTION_POWER_CONNECTED`/`DISCONNECTED` receivers, registered at runtime.
  - Pause `AudioRecord` inside the still-running foreground service rather than stopping the service. A stopped microphone service can't be restarted from the background without a user action or R3.
- *Untested:* whether every phone lets a running microphone service reopen the mic after a pause. Check that on your phone.

**B6. On-device speech-to-text for English turns**

- **ML Kit GenAI Speech Recognition** runs on-device, but it is in **beta** ("not subject to any SLA or deprecation policy"):
  - *Basic* mode needs API 31+.
  - *Advanced* mode needs Pixel 10/11 or listed Snapdragon/MediaTek/Exynos chips.
  - Languages: `en-US`, `hi-IN` (beta), and **no Telugu**.
  - It "is not supported on devices with an unlocked bootloader" ([ML Kit GenAI Speech Recognition](https://developers.google.com/ml-kit/genai/speech-recognition/android)).
- **The platform `SpeechRecognizer.createOnDeviceSpeechRecognizer`** is an alternative. Its reference page now marks it "Deprecated in API level 10000", meaning deprecated in a future, unreleased version. The class docs also say SpeechRecognizer "is not intended to be used for continuous recognition, which would consume a significant amount of battery" ([SpeechRecognizer](https://developer.android.com/reference/android/speech/SpeechRecognizer)). So use it per turn, never for the wake word.
- Effect: no upload per English turn.
- Trade-offs: accuracy versus Deepgram, device coverage, and Telugu stays on Groq.

**B7. Use the assistant gesture instead of always-on listening.** See R3. This is the only route to zero idle cost with hands-free summoning by a button.

**B8. Respect the user's background restriction**

- If `ActivityManager.isBackgroundRestricted()` is true, the user has chosen to limit Karen. "Foreground services cannot be started unless an app activity is in the foreground" ([ActivityManager](https://developer.android.com/reference/android/app/ActivityManager#isBackgroundRestricted())).
- Show that state in Settings instead of retrying.

Deferred work (WorkManager/JobScheduler) and batching for Phase 1 are already designed in `phase1-workflow-efficiency.md`.

## Wake-word engines for a free personal app

| Engine | Licence | Custom "Karen" | Android / Flutter | Size / RAM (published) | Verdict |
|---|---|---|---|---|---|
| **sherpa-onnx keyword spotting** | Code Apache-2.0 (GitHub licence API). The KWS docs page states no model licence | **Open-vocabulary**: "you can specify any keywords without re-training the model". The keyword is converted to tokens with `sherpa-onnx-cli text2token`, with a per-keyword boost and threshold ([KWS docs](https://k2-fsa.github.io/sherpa/onnx/kws/index.html)) | Prebuilt Android KWS APKs; Kotlin API. Flutter package `sherpa_onnx` 2.0.4, Apache-2.0, lists keyword spotting and VAD ([pub.dev](https://pub.dev/packages/sherpa_onnx)) | English `gigaspeech-3.3M` int8: encoder 4.6 MB + decoder 272 KB + joiner 160 KB ≈ **5 MB on disk**. Trained on GigaSpeech, English only. A zh-en 3M model offers 160 ms latency at chunk 8 ([pretrained models](https://k2-fsa.github.io/sherpa/onnx/kws/pretrained_models/index.html)). RAM not published | **Recommended.** No training; changing the wake word means editing a text file. Check the model's licence before relying on it |
| openWakeWord | Code Apache-2.0. "All of the included pre-trained models are licensed under … CC BY-NC-SA 4.0" | Train your own: a Colab notebook makes "a custom model very quickly (<1 hour)", trained on synthetic speech | No official Android build; community ports. English only | "a single core of a Raspberry Pi 3 can run 15-20 openWakeWord models simultaneously". Targets "<5% false-reject" and "<0.5/hour false-accept" ([README](https://github.com/dscripka/openWakeWord)). Size/RAM not published | Runner-up. Good accuracy data, but you must port it and train a model |
| Porcupine | Repo Apache-2.0, but runtime needs a Picovoice AccessKey | Console-trained | Official Android/Flutter SDKs | — | **No.** "there are no dedicated free or paid plans for personal or non-commercial use"; the trial is "a one-time offer" ([Picovoice FAQ](https://picovoice.ai/docs/faq/general/)) |
| Vosk (grammar-restricted) | Apache-2.0 (code and listed models) | Give a word list such as `["karen", "[unk]"]` to `KaldiRecognizer` ([vosk-api example](https://github.com/alphacep/vosk-api/blob/master/python/example/test_words.py)) | Android library | "Small model typically is around 50Mb in size and requires about 300Mb of memory in runtime". `small-en-us` is 40 MB, `small-hi` 42 MB, `small-te` 58 MB at 87.9 WER ([models](https://alphacephei.com/vosk/models)) | **No** for an always-on wake word on 4–6 GB phones: too much RAM |
| TensorFlow Lite micro_speech | Apache-2.0 | Only "yes" and "no"; a new word needs your own training data | TFLite runs on Android | "a less than 20 kB model" ([README](https://github.com/tensorflow/tflite-micro/tree/main/tensorflow/lite/micro/examples/micro_speech)) | No: you'd have to collect your own data, and accuracy for a name is unknown |
| Snowboy | GitHub reports `NOASSERTION` | Training service is gone | Old | — | **No.** KITT.AI shut it down on Dec 31, 2020: "only community support will be available"; last push 2021 ([repo](https://github.com/Kitt-AI/snowboy)). Not formally archived, but discontinued |
| Android hardware hotword (`AlwaysOnHotwordDetector`) | — | — | Not in the public SDK (see R3) | — | Not available to Karen |

**Plan:**

1. Use sherpa-onnx KWS behind Silero VAD.
2. Keep Deepgram as the optional second check on the short clip after a local hit.
3. Start with the Flutter package inside today's engine. That gives the battery and data win at once.
4. Then move the same engine into the native `:listen` process (R1) for the memory win.

## Ranked list: memory and battery together

Impact is a judgement from the mechanisms above, since nothing has been measured yet. Effort: S = hours, M = a day or two, L = a week or more.

### Quick wins in today's code

| # | Fix | Helps | Impact | Effort | Trade-off |
|---|---|---|---|---|---|
| 1 | M1: drop `flutter_tts`; lazy `TextToSpeech` with a 30 s idle shutdown | RAM (whole phone) | High: un-pins another app's process | S–M | First Telugu/Hindi phone-voice line is slower |
| 2 | B5: "listen only when screen on / charging / not in quiet hours" | Battery, RAM | High while it applies | S–M | No hands-free wake outside those windows |
| 3 | M2: keep text only in the notification cache | RAM | Medium (up to several MB) | S | None |
| 4 | M3: `LeakVM=false` | RAM after swipe-away | Medium with background listening off | S | Slower cold open |
| 5 | B1: effects off while asleep | Battery | Unknown; test | S | Possible change in wake accuracy |
| 6 | M4: typed-data WAV building | RAM spikes, GC/battery | Low–medium | S | None |
| 7 | B4: Opus uploads | Battery, data | Medium (13–16× fewer bytes) | M | Native encode step |
| 8 | M5: release caches on hide, trim history | RAM | Low | S | None |
| 9 | M6: `OldGenHeapSize` ceiling | RAM worst case | Low (guard rail) | S | Out-of-memory crash if set too low |

### Bigger redesigns

| # | Fix | Helps | Impact | Effort | Trade-off |
|---|---|---|---|---|---|
| A | sherpa-onnx KWS + Silero VAD (the earlier note's fix 1, with a concrete engine) | Battery, data, privacy | Highest for battery | M (Flutter package) | Tuning false accepts and misses; APK grows by the onnxruntime and model size |
| B | R1: native `:listen` process; Flutter only on wake | RAM, battery | Highest for RAM | L | Extra wake latency; more native code |
| C | R2: native notification capture in `:capture` | RAM | High whenever notification access is on | M | Replaces the plugin's listener; also completes #13 |
| D | R3: digital assistant role | Battery (zero-cost trigger) | High for users who accept a button press | M–L | Replaces Google's assistant on the gesture |
| E | B6: on-device STT for English turns | Battery, data | Medium | M | Beta API, device/language limits, no Telugu |
| F | R4: memory budgets | RAM | Low until Android 17 QPR2 is common | S | Needs measured numbers first |

Suggested order:

1. Items 1, 3, 4 and 6 (one small PR).
2. Then A.
3. Then C, together with #13.
4. Then B.
5. Then D if hands-free wake isn't essential.

## How to measure on your own phone

Package: `com.koushik.anvi`. Use the release APK from `build_android.bat`. Debug builds are "not representative" ([App size](https://docs.flutter.dev/perf/app-size)).

**States to measure.** For each, wait 5 minutes idle with the screen off, then take readings:

- **S1:** Karen on screen, asleep.
- **S2:** background listening on, app in Recents.
- **S3:** background listening on, swiped away.
- **S4:** background listening off, notification access on, swiped away.
- **S5:** S4 with notification access off.

**Memory readings:**

1. `adb shell dumpsys meminfo com.koushik.anvi`. Record:
   - `TOTAL` PSS ("a good measure for the actual RAM weight of a process");
   - `Private Dirty` (only freed when the process dies);
   - the `Native Heap`, `Graphics`/`GL mtrack` and `.so mmap` rows ([dumpsys meminfo](https://developer.android.com/tools/dumpsys#meminfo)).
2. `adb shell dumpsys meminfo com.google.android.tts`, or the phone's TTS package. Do this before and after M1.
3. Process state:
   - `adb shell dumpsys activity processes com.koushik.anvi`: look for `TOP`, `FGS`, `BFGS`/`PERC` or `CACHED`, and the `<=Proc{…}` line that names who is holding it up;
   - `adb shell ps -A | grep anvi`, then `adb shell cat /proc/<pid>/oom_score_adj`: 900+ means cached ([Manage your app's memory: adb](https://developer.android.com/topic/performance/memory/manage-app-memory)).

   The goal of R1 and R2 is that the main process reaches 900+ in S3 and S4.
4. Over time: `adb shell dumpsys procstats --hours 3 com.koushik.anvi` gives min/avg/max PSS per state ([procstats](https://developer.android.com/tools/dumpsys#procstats)).
5. On the phone: Developer options > **Memory** shows "average memory usage … how much memory apps are using". **Running services** lists live services ([Developer options](https://developer.android.com/studio/debug/dev-options)). Menus vary by phone maker.
6. Dart heap versus native: run a **profile** build (`flutter run --profile`), since DevTools can connect in profile mode ([Build modes](https://docs.flutter.dev/testing/build-modes)). Open the DevTools Memory view, which separates "Objects (Dart and Flutter objects) in the heap" from native memory ([DevTools Memory](https://docs.flutter.dev/tools/devtools/memory)). Android Studio's Memory Profiler shows Java/native allocations ([Manage your app's memory](https://developer.android.com/topic/performance/memory/manage-app-memory)).
7. Android 17 phones only: `adb shell am memory-limiter status` ([Android 17](https://developer.android.com/about/versions/17/behavior-changes-all)).

**Battery and data:** use the batterystats, netstats, Power Profiler and `deviceidle` steps in the previous note (`phone-performance-and-battery.md`, "How to measure on your own phone"). Add the `wl` (wake lock) and `m` (mobile radio active time) fields from `dumpsys batterystats --checkin` ([dumpsys battery](https://developer.android.com/tools/dumpsys#battery)).

**Before/after method:**

1. Same phone, same apps open, battery above 50 %, Wi-Fi only.
2. Reboot, open Karen, then run state S*n* three times and take the median.
3. Change one fix at a time and rebuild.
4. For battery, run the same 3-hour scripted day (A/B/C rooms from the previous note) with `dumpsys batterystats --reset` at the start.
5. Record the results in a table: state × fix → TOTAL PSS, oom_score_adj, TTS PSS, mAh, mobile radio time, MB uploaded.

## Open points

- **No MB figures exist** for an idle Flutter engine, the Dart VM, Google TTS, onnxruntime with the KWS model, or a second process's overhead. Only the steps above settle them.
- **The sherpa-onnx English KWS model's licence** isn't stated on its docs page. Check its release page before relying on it. How well it spots "Karen" in Indian-English accents also needs a test (it was trained on GigaSpeech).
- **Pausing `AudioRecord` inside a running microphone service** and reopening it later from the background (B5) isn't spelled out in Android's docs. Test it.
- **Wake latency of R1** (Flutter cold start after the native wake) is unknown. Time it before committing to R1. If it's too slow, a middle ground is to keep the main process alive but destroy only the engine (M3).
