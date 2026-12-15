# Will Karen make the phone slow, and what does she cost in battery?

Research for the owner's question: "My first priority is the mobile app. Will all these features make my phone slow? What about battery usage?" It covers today's app and the Phase 1 plans in map #6 (children #7, #9, #10, #13, #14).

Researched 2026-12-15. Code facts come from `version-1.1` at commit `bbdcd8e`. Plugin facts come from the exact plugin versions in `mobile/pubspec.lock`, read from the local pub cache: `flutter_foreground_task` 10.0.0, `record_android` 1.5.2, `notification_listener_service` 1.0.0 and `wakelock_plus` 1.7.0. Flutter facts come from the installed SDK, Flutter 3.41.4. Platform facts come from developer.android.com and the other primary sources linked inline.

**No battery or RAM figures were measured.** No primary source gives numbers for "a phone with the mic open all day". Where a number appears below, it is either quoted from a source or worked out from constants in Karen's code, and it is labelled as such. [How to measure on your own phone](#how-to-measure-on-your-own-phone) says how to get real numbers.

## Answer

**Will it make the phone slow?** Not in a way you would feel day to day. The per-sound processing is tiny. The real cost is memory: with background listening on, Karen's whole Flutter engine stays in RAM all the time, and Android treats it as "visible". Other apps then get cleared from memory sooner and take longer to reopen. That matters more on a 4–6 GB phone than on an 8 GB+ phone. There's no primary-source figure for how much RAM that is, so measure it (see below).

**Battery: almost all of the cost is one feature, background listening (the always-on "Karen" wake word).** It is **on by default** (`mobile/lib/store.dart:17`). While it runs:

- Karen holds a CPU wake lock with no timeout.
- She asks for a high-performance Wi-Fi lock.
- The microphone runs with echo cancellation, noise suppression and auto-gain.
- Every sound loud enough to pass the voice detector, about 2–5 seconds of audio, is uploaded to Deepgram to check whether it was "Karen".

So the phone never gets to deep-sleep the CPU. Every time someone talks or the TV plays nearby, the radio wakes up too. Everything else Karen does today is either small (the notification listener, timers) or only happens during a conversation.

**Mobile data:** each wake-word check uploads raw 16 kHz audio at about 32 KB per second, so a typical short phrase is about 80 KB. Arithmetic from the code gives these rough rates:

- Quiet room: near zero.
- One voice-like sound a minute: about 5 MB an hour.
- A TV or conversation nearby: tens of MB an hour, with a ceiling of about 115 MB an hour.

**Phase 1** can be cheap if it is event-driven:

- Read WhatsApp from notifications as they arrive. Don't poll.
- Check Gmail, the college mail and the portal on the laptop, not the phone.
- Push Offers to the phone with Firebase Cloud Messaging (FCM). Don't keep a connection open or poll.

**Top changes, ranked:**

1. Replace the cloud wake-word check with an on-device wake-word engine.
2. Turn background listening off by default and add a quick way to turn it on.
3. Stop asking for the Wi-Fi lock, and test whether the wake lock is needed at all.

Details and trade-offs are [below](#changes-that-cut-battery-use-ranked).

## What runs today, and when

"Always" means always while background listening is on, including screen off and app swiped away. With background listening off, those rows run only while Karen is on screen.

| What | When it runs | What it does | Where |
|---|---|---|---|
| Foreground service, type `microphone` | Always (background listening on, the default) | Keeps the process alive, shows the "Karen is listening" notification | `mobile/lib/background.dart:29-45`, `mobile/android/app/src/main/AndroidManifest.xml:61-64`, default `mobile/lib/store.dart:17` |
| Partial CPU wake lock, no timeout | Always, from service start to service stop | `allowWakeLock: true` makes the plugin call `newWakeLock(PARTIAL_WAKE_LOCK, "ForegroundService:WakeLock").acquire()` with no timeout | `mobile/lib/background.dart:21`; plugin `ForegroundService.kt:288-289, 426-436` (`@SuppressLint("WakelockTimeout")`) |
| Wi-Fi lock `WIFI_MODE_FULL_HIGH_PERF` | Always | `allowWifiLock: true`. The plugin's default is `false`, so Karen turns it on on purpose | `mobile/lib/background.dart:22`; plugin `ForegroundService.kt:438-446`, default `ForegroundTaskOptions.kt:38,70` |
| Flutter engine kept alive after swipe-away | Always | The engine is cached and not destroyed with the window while `keepAlive` is true | `mobile/android/app/src/main/kotlin/com/koushik/anvi/MainActivity.kt:37-53`, `mobile/lib/background.dart:53-58` |
| Microphone stream | Always (asleep = listening for "Karen") | 16 kHz mono PCM, with `echoCancel`, `noiseSuppress` and `autoGain` on, from the `voiceRecognition` source | `mobile/lib/voice.dart:173-189`, `mobile/lib/assistant.dart:137-145` |
| Per-chunk work | Every audio chunk | Native side: a reader thread blocks on `AudioRecord.read`. The buffer is 2× the device minimum, so chunk size and rate depend on the device. It computes a dB level, then posts each chunk to the Android main thread and on to Dart. Dart side: an RMS loop over every sample, a noise-floor update and a ~0.5 s lead-in buffer | plugin `RecordThread.kt:108-113`, `PCMReader.kt:56-63, 132`, `RecorderRecordStreamHandler.kt:23`; `mobile/lib/voice.dart:207-264` |
| Wake-word upload | Each voice-like sound while asleep | A sound counts if it stays over the threshold for 160 ms. The clip ends after 600 ms of silence. Clips longer than 4.5 s of speech are dropped. The clip goes to `POST api.deepgram.com/v1/listen` as WAV (nova-3, `keyterm`=wake word), with up to 3 tries on network errors. Only one check runs at a time; sounds heard meanwhile are dropped | `mobile/lib/voice.dart:230-262`, `mobile/lib/voice.dart:32-45, 78-91`, `mobile/lib/assistant.dart:147-160` |
| Notification listener | Each notification posted **or removed**, from any app | The system calls the plugin. For every event the plugin renders the app icon to a lossless PNG, also renders the large icon, and maybe a JPEG of the picture. It broadcasts all of this, and Dart then discards removals and keeps the last 60 | plugin `NotificationListener.java:138-217, 228, 249`; `mobile/lib/phone_skills.dart:172-181`; manifest `AndroidManifest.xml:66-74` |
| Orb animation | Only while Karen's screen is visible, in every mode including asleep | A `Ticker` redraws about 690 particles (300 + 280 + 110) plus edges each frame | `mobile/lib/orb.dart:35-41, 93-100` |
| Timers | Only on screen | A suggestion rotates every 7 s; the Diagnostics screen redraws every 150 ms | `mobile/lib/main.dart:254-256`, `mobile/lib/screens.dart:443` |
| Screen kept on | While awake (in a conversation) | `WakelockPlus.enable()` sets `FLAG_KEEP_SCREEN_ON` on the window | `mobile/lib/assistant.dart:168, 183`; plugin `Wakelock.kt:28-30` |
| Conversation | Only after "Karen" | Speech-to-text per utterance (Deepgram, or Groq for Telugu/Hindi), the Brain (an LLM call), and text-to-speech clips. While Karen speaks, the mic stays open for barge-in and those clips are uploaded too | `mobile/lib/assistant.dart:229-238, 252-258, 286-318, 355-473`, `mobile/lib/voice.dart:61-126` |
| **No idle timeout** | While awake | After waking, Karen listens until told to sleep. An empty transcript just loops back to listening. Non-empty speech nearby, such as a TV, becomes a full turn: Brain call plus speech | `mobile/lib/assistant.dart:298-318` (nothing calls `goToSleep` on a timer) |

When the app is backgrounded with background listening off, Karen stops the mic and the player (`mobile/lib/assistant.dart:476-485`, called from `mobile/lib/main.dart:333`). Flutter also stops producing frames when the app is `hidden`, `paused` or `detached` (Flutter 3.41.4 `packages/flutter/lib/src/scheduler/binding.dart:420-426`), so the orb costs nothing off screen.

## (a) Will it make the phone slow?

**CPU per audio chunk is tiny.** At 16,000 samples a second, the Dart loop does one multiply-add per sample (`mobile/lib/voice.dart:211-216`), and the plugin does a similar pass in Kotlin (`PCMReader.kt:63`). That is trivial for a phone CPU, so it won't make apps feel sluggish. The cost of this work is that it never stops (see battery below), not its speed.

**RAM is the real "slowness" factor.**

- With background listening on, the cached Flutter engine stays alive after swipe-away (`MainActivity.kt:37-53`). That engine holds the Dart VM, Karen's isolate, the HTTP client and the conversation.
- Flutter's docs say "The Dart VM never shuts down after it's started". Each engine has its own isolate plus helper threads, such as one for the GPU and one for image decoding ([Flutter: add-to-app performance](https://docs.flutter.dev/add-to-app/performance)).
- Android ranks a process with a foreground service as a **visible process**. Such processes "aren't killed unless doing so is required to keep all foreground processes running". Cached processes, meaning other apps you left recently, are the ones Android kills when it needs memory ([Processes and app lifecycle](https://developer.android.com/guide/components/activities/process-lifecycle)).
- So Karen's memory is effectively reserved. On a phone short of RAM, other apps restart from scratch more often, and the phone feels slower when you switch apps.

No Flutter or Android page gives an MB figure for an idle Flutter engine. Measure it with `adb shell dumpsys meminfo com.koushik.anvi` and read `TOTAL` PSS. [`dumpsys`](https://developer.android.com/tools/dumpsys#meminfo) calls this "a good measure for the actual RAM weight of a process".

**Main-thread hiccups (Karen's own UI only).**

- Since Android 7, notification-listener callbacks run on the app's main thread ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService)).
- The plugin encodes PNG/JPEG on every event (see the table), and the `record` plugin posts every audio chunk to the same main thread (`RecorderRecordStreamHandler.kt:23`).
- A burst of notifications, such as a busy WhatsApp group, could therefore make Karen's own orb stutter briefly. It would not slow other apps.

## (b) Battery cost of each feature, ranked

No primary source gives mA or %/hour for these. The ranking comes from which Android mechanisms each feature uses and how long it holds them. Measure before and after any change.

### 1. Always-listening wake word (background listening), by far the largest

It has two separate costs.

**Base cost, paid 24 hours a day even in a silent room:**

- **CPU never suspends.** A partial wake lock "Ensures that the CPU is running"; with the power button pressed, "the CPU will be kept on until all partial wake locks have been released" ([PowerManager.PARTIAL_WAKE_LOCK](https://developer.android.com/reference/android/os/PowerManager#PARTIAL_WAKE_LOCK)).
  - Android warns "Device battery life will be significantly affected by the use of this API", and that wake locks "can have a dramatic impact on the device's battery life" ([Use wake locks](https://developer.android.com/develop/background-work/background-tasks/awake/wakelock)).
  - The plugin holds one from service start to stop (`ForegroundService.kt:288-289, 426-436`).
  - For scale: Google Play's Android vitals flags an app as "excessive" when its non-exempt partial wake locks add up to "2 or more hours in a 24-hour period". Karen's adds up to about 24. The exemption covers wake locks created by audio APIs, not a plain app wake lock like this one ([Excessive partial wake locks](https://developer.android.com/topic/performance/vitals/excessive-wakelock)). This only affects Play listings, but it shows where Google draws the line.
- **Wi-Fi kept out of power save.** In `WIFI_MODE_FULL_HIGH_PERF`, "Wi-Fi will not go to power save … The lock is active even when the device screen is off". The mode "will consume more power".
  - Android deprecated it in API 34 "due to the impact … on power dissipation". Requests now get the low-latency lock, which is only active with the screen on and the app in the foreground ([WifiManager](https://developer.android.com/reference/android/net/wifi/WifiManager#WIFI_MODE_FULL_HIGH_PERF)).
  - So the lock costs most on older Android versions. On newer ones it mostly does nothing in the background.
- **Mic plus audio effects plus a constant stream of chunks** pass from a native thread to the main thread to Dart (see the table). How many chunks a second depends on the device's minimum `AudioRecord` buffer (`PCMReader.kt:132`). No primary source gives the power draw of an open mic.
- **Doze doesn't rescue this.** In Doze, Android "Ignores wake locks" and "Suspends network access" ([Doze and App Standby](https://developer.android.com/training/monitoring-device-state/doze-standby)). But Android's power table lists **no network restriction** for an app "running a foreground service" ([Power management restrictions](https://developer.android.com/topic/performance/power/power-details)). The `microphone` service type exists to "Continue microphone capture from the background" ([Foreground service types](https://developer.android.com/develop/background-work/services/fgs/service-types#microphone)).
  - In practice the always-listening design keeps working, and keeps costing, overnight.
  - Whether a given phone still suspends the CPU between chunks is device-specific. Test it with `adb shell dumpsys deviceidle force-idle` (same page).
- **The battery-optimisation exemption removes the last brake.** Karen asks for it automatically when background listening is turned on (`mobile/lib/screens.dart:94`). An app on that list gets "most power saving features" switched off ([PowerManager.isIgnoringBatteryOptimizations](https://developer.android.com/reference/android/os/PowerManager#isIgnoringBatteryOptimizations(java.lang.String))). Google Play policy forbids asking for it "unless the core function of the app is adversely affected" ([Doze and App Standby](https://developer.android.com/training/monitoring-device-state/doze-standby#support_for_other_use_cases)).

**Per-sound cost, which grows with how noisy your surroundings are:**

- Each wake-word check is a separate HTTPS upload (`mobile/lib/assistant.dart:151`). Android's guide calls the radio "potentially one of your app's most significant sources of battery drain".
- After each transfer the radio stays at higher power for a "tail time". On the guide's example 3G network, a single transfer keeps it drawing energy "for at least 18 seconds". A "one second data transfer, three times a minute, will keep the wireless radio perpetually active" ([Optimize network access](https://developer.android.com/develop/connectivity/network-ops/network-access-optimization)).
- Tail times on 4G/5G are set by the carrier and aren't in the guide (same page). A TV or a conversation nearby can trigger checks every few seconds, and that is exactly the pattern Android warns about.

### 2. Being awake in a conversation: highest cost per minute, but short

While awake, these all run together:

- the screen, kept on with `FLAG_KEEP_SCREEN_ON` while Karen is on screen
- the mic
- a speech-to-text upload per utterance
- a streamed Brain (LLM) call
- text-to-speech downloads and loudspeaker playback
- barge-in uploads while Karen talks (`mobile/lib/assistant.dart:229-238`)

That is fine for a two-minute exchange. **The risk is that Karen never goes back to sleep by herself** (`mobile/lib/assistant.dart:298-318`). If you walk away while she's awake, the screen stays on, and speech nearby keeps turning into Brain calls and spoken replies.

### 3. The orb animation, only while Karen is on screen

The orb redraws about 690 particles every frame in every mode, including asleep (`mobile/lib/orb.dart:35-41, 93-100`). It stops when the app is hidden (Flutter `binding.dart:420-426`). The cost is GPU and CPU while you look at Karen, on top of the screen itself. To measure it, run `adb shell dumpsys gfxinfo com.koushik.anvi` ([dumpsys](https://developer.android.com/tools/dumpsys#ui)) or use Flutter DevTools.

### 4. The notification listener: small, event-driven

The system calls Karen only when a notification is posted or removed ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService)). There is no polling.

The waste is in the plugin. For **every** app's notification, and for removals too, it renders icons to PNG and broadcasts them (`NotificationListener.java:138-217, 228`). Dart then throws most of it away (`mobile/lib/phone_skills.dart:175`). The cost grows with how many notifications you get, and it is tiny next to item 1.

### 5. Wake word with background listening off

The mic and wake-word uploads run only while Karen is on screen (`mobile/lib/assistant.dart:476-485`). The screen is already the big consumer then, and there's no wake lock or Wi-Fi lock. This is cheap.

### 6. Timers

The 7 s suggestion timer and the 150 ms diagnostics refresh run only on screen. They are negligible.

## (c) Mobile data used by the cloud wake-word check

This is arithmetic from the code, not a measurement.

- **Format:** raw 16-bit mono PCM at 16,000 Hz in a WAV (`mobile/lib/voice.dart:151, 176-179, 266-288`). That is 16,000 × 2 = **32,000 bytes per second of audio**. The request body isn't compressed.
- **Clip length while asleep:**
  - up to ~0.5 s of lead-in (`voice.dart:223-226`: it keeps 16,000 bytes)
  - plus the speech
  - plus 600 ms of trailing silence (`voice.dart:246`)
  - Clips with more than 4.5 s of speech are dropped, not sent (`voice.dart:247, 250, 258`).
  - So one check uploads **at most ~160 KB**. A short "Karen, what's the time?" with about 1.5 s of speech is about 2.6 s, or **~83 KB**.
- **How often:**
  - Any sound above the adaptive threshold for 160 ms starts a clip (`voice.dart:230-238`). Clips with less than 250 ms of voiced audio are dropped (`voice.dart:249`).
  - Only one check is in flight at a time (`assistant.dart:148-149`).
  - Network failures retry up to 3 times (`voice.dart:32-45`).
- **Rough rates, assuming ~83 KB per check and ignoring HTTPS overhead and the small JSON reply:**

| Surroundings | Checks per hour (assumed) | Upload per hour |
|---|---|---|
| Quiet room, nobody talking | ~0 | ~0 |
| Occasional speech, ~1 a minute | 60 | ~5 MB |
| TV or conversation nearby, ~1 every 5 s | 720 | ~60 MB |
| Ceiling: audio sent almost back-to-back | — | ~32 KB/s × 3600 s ≈ 115 MB |

Telugu/Hindi conversation turns go to Groq instead (`voice.dart:63-77`), but wake checks always go to Deepgram (`voice.dart:63`, `wake: true`). Deepgram accepts compressed formats such as FLAC and Opus as well as WAV ([Deepgram: supported audio formats](https://developers.deepgram.com/docs/supported-audio-formats)), so compressing would shrink each upload. It would not reduce how often the radio wakes.

These numbers also mean that ambient speech from people near the phone, not just the owner, is sent to Deepgram whenever background listening is on.

To measure your real figure, see Settings → Network → app data usage for Karen, or [`adb shell dumpsys netstats detail`](https://developer.android.com/tools/dumpsys#network). Karen's Diagnostics screen doesn't count wake checks today (`mobile/lib/diag.dart:3-13` has `wakeHeard` only). Adding a counter for checks and bytes would make this visible.

## (d) Phase 1: what each feature adds, and the battery-friendly way to build it

### WhatsApp from chosen senders, read in the background (issue #13)

- **Use the notification listener Karen already has.** It is event-driven, so the cost is per message, not per minute. Never poll `getActiveNotifications()` on a timer.
- **Problem: capture currently depends on the Flutter engine running.**
  - Dart subscribes in the UI (`mobile/lib/main.dart:253`). The plugin delivers events through a receiver it registers only while Dart listens (`NotificationListenerServicePlugin.java:175`).
  - With background listening off and the app swiped away, the engine is destroyed (`MainActivity.kt:48-53`), and messages would be missed.
  - Keeping background listening on just to catch WhatsApp would pay the 24-hour mic and wake-lock cost for a feature that needs neither.
- **Battery-friendly build:**
  - Do the filter and the save **natively, inside the `NotificationListenerService`**, in a small Kotlin class. Android binds that service itself, so it works without the mic service.
  - Check `packageName == "com.whatsapp"` (and `com.whatsapp.w4b`) and the chosen senders **before** any icon encoding.
  - Append only matching messages to storage.
  - Hand the saved messages to Dart when Karen next runs.
- **Narrow what Android sends.** The platform supports manifest meta-data such as `android.service.notification.default_filter_types` = `conversations|alerting` and `disabled_filter_types` = `ongoing|silent`, so the listener isn't called for media players, downloads and other ongoing notifications ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService)).
- If a message must go to the Brain to decide whether it holds a Deadline, **batch** those calls rather than making one per message (radio tail time, as above). Or only send messages from the chosen senders.

### Gmail, the college email and the college portal (issues #12, #14)

- **Check these on the laptop, not the phone.** The Gmail research (#12) already designs this for Karen's Python app on Windows, which runs on mains power. The portal likely needs a signed-in browser (#14), which also belongs on the laptop.
- **Free bonus on the phone:** the Gmail and Outlook apps already get new mail through their own push. Karen's notification listener sees each new-mail notification (sender, subject, a snippet) at no extra polling cost. This is limited to what the mail app chooses to notify about.
- **If a phone-side check is ever needed**, use WorkManager periodic work, never a timer in the foreground service:
  - The minimum interval is 15 minutes ([Define work requests](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work#schedule_periodic_work)).
  - Use something like 1–3 hours with a flex window, with `NetworkType.CONNECTED` and `BatteryNotLow` constraints (same page, [Work constraints](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work#work-constraints)).
  - Check every source in one run, so the radio wakes once.
  - Expect Android to delay the work: Doze defers WorkManager jobs to maintenance windows ([Doze](https://developer.android.com/training/monitoring-device-state/doze-standby)). Standby buckets cap job time; for example, the *rare* bucket gets "10 minutes in a rolling 24 hour period" ([Power management restrictions](https://developer.android.com/topic/performance/power/power-details)).
  - The Flutter `workmanager` plugin runs Dart "in the background, even when your app is closed" ([pub.dev/packages/workmanager](https://pub.dev/packages/workmanager)), which means starting Dart for each run. For a tiny check, a Kotlin worker is lighter.

### Offers shown as phone notifications (issue #10)

- **If the laptop makes the Offer, push it with Firebase Cloud Messaging.** Don't let the phone poll the laptop or hold its own socket.
  - Android's Doze guide recommends FCM because it is "a single, persistent connection to the cloud" shared by all apps, and is "optimized to work with Doze and App Standby".
  - Use the `RemoteNotification` type for user-visible, time-sensitive messages. `BackgroundSync` messages "may be delayed or throttled" ([Doze and App Standby: Use FCM](https://developer.android.com/training/monitoring-device-state/doze-standby#using_fcm)).
  - Apply quiet hours (11 PM–7 AM) and the Briefing batching **on the sender**, so the phone isn't woken at night at all.
  - Trade-off: FCM needs a Firebase project, the FCM SDK in the app, and server credentials on the laptop.
- **If the phone makes the Offer**, for example from a WhatsApp message, posting a local notification costs almost nothing.

## Changes that cut battery use, ranked

1. **On-device wake word, so audio is uploaded only after a local engine hears "Karen".** This removes most uploads and radio wakeups, which is most of the data use, and stops ambient speech leaving the phone. Keep Deepgram as an optional second check on the short clip that follows.
   - Options:
     - [openWakeWord](https://github.com/dscripka/openWakeWord): the code is Apache-2.0, but the pre-trained models are CC BY-NC-SA 4.0. It takes 16 kHz 16-bit PCM in 80 ms frames, "a single core of a Raspberry Pi 3 can run 15-20 openWakeWord models simultaneously in real-time", and custom words are trained with a notebook. It has no official Android build; community Kotlin/ONNX ports exist.
     - [Porcupine](https://github.com/Picovoice/porcupine): has Android and Flutter SDKs and needs an AccessKey. Picovoice's FAQ says "there are no dedicated free or paid plans for personal or non-commercial use" and offers only a one-time trial ([FAQ](https://picovoice.ai/docs/faq/general/)).
   - Trade-offs:
     - You have to train and tune a "Karen" model, and changing the wake word means retraining.
     - Some false accepts and misses (openWakeWord's own targets are "<5% false-reject" and "<0.5/hour false-accept").
     - A bigger APK.
     - The mic and CPU still run all day, so the base cost from ranking item 1 stays.
   - Cheaper interim step: send FLAC instead of WAV. That cuts data, but not radio wakeups.
2. **Turn background listening off by default** (`mobile/lib/store.dart:17` → `false`), and make it quick to turn on.
   - Android lets a microphone service start from a tap on a **notification** or an **app widget**, even while the app is in the background ([While-in-use exemptions](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start#wiu-restrictions-exemptions)). So a "Listen" button in a notification, or a home-screen widget, works without opening Karen.
   - Trade-off: no hands-free "Karen" with the screen off unless you switch it on.
3. **Drop `allowWifiLock`, and test without `allowWakeLock`** (`mobile/lib/background.dart:21-22`).
   - Android's guidance: if suspending "wouldn't be detrimental … do not use a wake lock" ([Choose the right API to keep the device awake](https://developer.android.com/develop/background-work/background-tasks/awake)).
   - Android's docs don't say whether an open `AudioRecord` keeps the CPU awake by itself. So test it: with the wake lock off and the screen off for 30+ minutes, does "Karen" still work? Try under `dumpsys deviceidle force-idle` too.
   - Trade-off: if capture stalls on your phone, keep the wake lock and drop only the Wi-Fi lock. Without the Wi-Fi lock, the first request after idle may be slightly slower.
4. **Auto-sleep when awake and idle.** For example, go back to sleep after 60–120 s without a real request (`mobile/lib/assistant.dart:286-318`). This releases the keep-screen-on flag and stops stray speech from turning into Brain calls.
   - Trade-off: you say "Karen" again after a long pause.
5. **Filter notifications natively before doing any work.** Check the package and the chosen senders first, skip icon encoding, and set the filter-type meta-data (see Phase 1). This is needed for #13 anyway.
   - Trade-off: a small Kotlin class to maintain, or a fork of the plugin.
6. **Back off on low battery.**
   - Pause background listening when Battery Saver is on (`PowerManager.isPowerSaveMode()`) or the battery is low. Android's docs say apps in this mode "should reduce their functionality in order to conserve battery as much as possible" ([PowerManager.isPowerSaveMode](https://developer.android.com/reference/android/os/PowerManager#isPowerSaveMode())).
   - Stop auto-requesting the battery-optimisation exemption (`mobile/lib/screens.dart:94`) unless OEM killing is actually seen.
   - Trade-off: Karen is deaf when the battery is low. On aggressive OEMs, the service may get killed without the exemption. [dontkillmyapp.com](https://dontkillmyapp.com/) ranks Huawei, Xiaomi, OnePlus and Samsung worst (5/5).
7. **Calm the orb while asleep.** Lower the frame rate or pause the `Ticker` when the mode is `sleep` (`mobile/lib/orb.dart:35-41`).
   - Trade-off: a less lively idle screen.

## How to measure on your own phone

Package name: `com.koushik.anvi` (`mobile/android/app/build.gradle.kts:24`).

Run three tests of a few hours each, on battery, with the same screen time:

- **(A)** background listening off
- **(B)** background listening on, in a quiet room
- **(C)** background listening on, with a TV or people talking nearby

Compare these readings:

1. **Battery-usage screen:** Settings → Battery → Battery usage. Look for Karen's share and its "background" time. Menus differ by phone maker ([Android Help](https://support.google.com/android/answer/7664692)).
2. **Mobile data per app:** Settings → Network → data usage → Karen, or [`adb shell dumpsys netstats detail`](https://developer.android.com/tools/dumpsys#network).
3. **batterystats** ([Batterystats setup](https://developer.android.com/topic/performance/power/setup-battery-historian), [dumpsys battery](https://developer.android.com/tools/dumpsys#battery)):
   ```
   adb shell dumpsys batterystats --reset
   # unplug, use the phone normally for a few hours, reconnect
   adb shell dumpsys batterystats --charged com.koushik.anvi > karen-batterystats.txt
   ```
   Look for:
   - the wake lock `ForegroundService:WakeLock` and its total time
   - Wi-Fi lock time
   - "mobile radio active" time
   - Karen's line in the estimated power use
4. **RAM:** `adb shell dumpsys meminfo com.koushik.anvi` (TOTAL PSS), or `adb shell dumpsys procstats --hours 3` for the average over time ([dumpsys: memory](https://developer.android.com/tools/dumpsys#meminfo)).
5. **Power rails, Pixel 6 or later only:** Android Studio's Power Profiler shows CPU, Wi-Fi, cellular and display power live. It measures the whole device, not one app ([Power Profiler](https://developer.android.com/studio/profile/power-profiler)).
6. **Doze behaviour:** run `adb shell dumpsys deviceidle force-idle`, check that "Karen" still wakes her, then `adb shell dumpsys deviceidle unforce` ([Test with Doze](https://developer.android.com/training/monitoring-device-state/doze-standby#testing_doze)).

## Open points

- **Device-specific facts:** how big audio chunks are and how often they arrive, how much a CPU awake 24/7 actually costs, and 4G/5G tail times. Only measuring on the user's phone settles these.
- **The user's phone model and Android version aren't known.** They decide whether the `HIGH_PERF` Wi-Fi lock matters (it matters most before Android 14) and how aggressively the maker kills background apps.
- **Untested:** whether the mic keeps working with the screen off and no app wake lock (change 3).
