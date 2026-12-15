# Keeping and filtering WhatsApp notifications in the background

Research for issue #13 (child of map #6). Question: what does Android give a notification
listener for WhatsApp, does the listener survive swipe-away / reboot / battery limits, does the
current Flutter package expose the useful data, and how should chosen senders' messages be saved
on the phone?

Researched 2026-12-15 against Android developer docs, AOSP source (`frameworks/base` at commit
[`1cdfff5`](https://github.com/aosp-mirror/platform_frameworks_base/tree/1cdfff555f4a21f71ccc978290e2e212e2f8b168)),
the `notification_listener_service` 1.0.0 source (the latest on pub.dev, read from the local pub
cache), WhatsApp's own help centre, and dontkillmyapp.com for OEM behaviour.

## Recommendation

**Capture in Kotlin, inside the notification listener itself, and write straight to app-private
storage. Do not rely on the Dart stream for capture.**

1. Add a small Kotlin class in `mobile/android/app/src/main/kotlin/com/koushik/anvi/`, e.g.
   `KarenNotificationListener`, that extends the plugin's
   `notification.listener.service.NotificationListener`, and point the manifest `<service>` at it
   (and update the component name in `MainActivity.rebindNotificationListener`). In
   `onNotificationPosted` it calls `super` (so the existing `read_notifications` tool keeps
   working) and then, for `com.whatsapp` / `com.whatsapp.w4b` only:
   - skips notifications with `FLAG_GROUP_SUMMARY` or `FLAG_ONGOING_EVENT`;
   - reads `NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)`; per
     message takes sender (`message.person?.name`), text, timestamp; takes the chat name from
     `getConversationTitle()` and group-ness from `isGroupConversation()`; falls back to
     `EXTRA_TITLE` / `EXTRA_TEXT` when there is no MessagingStyle;
   - keeps only messages whose sender or chat is on an allowlist (pushed from Dart over the
     existing `karen/share` MethodChannel and stored in a native `SharedPreferences` file);
   - de-duplicates on (package, chat, sender, timestamp, text) because each repost carries the
     earlier messages again;
   - appends to a small SQLite database in `noBackupFilesDir`, with a retention cap (e.g. 30
     days / N rows per sender).
2. Dart reads the stored messages through a new MethodChannel call (e.g. `savedMessages`) when the
   user asks, instead of keeping the in-memory `_recent` list as the only store.
3. Keep asking for "Unrestricted" battery (already in `background.dart`) and add an OEM help step
   (autostart / lock in recents on Xiaomi, Oppo, Vivo, realme; "never sleeping apps" on Samsung).
4. Before building, verify the WhatsApp facts below on the actual phone with a temporary
   `Log.d` dump of `extras` in the new listener: what WhatsApp posts for a 1:1 chat, a group,
   several messages, an open chat and a muted chat. WhatsApp's notification layout is not
   documented by WhatsApp, so the sections marked *unverified* need that check.

Why: the system keeps the listener bound independently of the Flutter UI, but the package
delivers events to Dart only while a Flutter engine is running and listening. After a reboot, or
after a swipe-away with background listening off, there is no engine, so today's code silently
drops everything. Native capture closes that gap with roughly one Kotlin file and no new plugin.

## 1. What a listener receives for WhatsApp

### What Android guarantees (documented)

- The listener gets `onNotificationPosted(StatusBarNotification, RankingMap)` for every
  notification an app posts, and `onNotificationRemoved` when it is cancelled.
  `getActiveNotifications()` returns only notifications that are still "outstanding", i.e.
  visible to the user. ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService))
- Chat apps are expected to use `MessagingStyle`. Its data is carried in the notification extras:
  `EXTRA_MESSAGES` ("an array of `MessagingStyle.Message` bundles"), `EXTRA_HISTORIC_MESSAGES`,
  `EXTRA_CONVERSATION_TITLE` (`android.conversationTitle`), `EXTRA_IS_GROUP_CONVERSATION`
  (`android.isGroupConversation`), and `EXTRA_MESSAGING_PERSON` (the device user).
  ([Notification](https://developer.android.com/reference/android/app/Notification))
- `NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(Notification)` rebuilds
  the style from another app's notification; it returns `null` when no MessagingStyle is set.
  It exists so an app "send[s] messaging information to another application".
  ([NotificationCompat.MessagingStyle](https://developer.android.com/reference/androidx/core/app/NotificationCompat.MessagingStyle))
- Each `Message` has a sender `Person`, text, timestamp, and optional data MIME type / URI
  (images). Messages are added "oldest first, the newest last".
  ([Notification.MessagingStyle](https://developer.android.com/reference/android/app/Notification.MessagingStyle))
- **Group chats:** the docs tell apps to set the conversation title to the group's name for
  multi-person chats and mark it with `setGroupConversation(true)`; each message carries its own
  sender `Person`. So the sender inside a group is per message, and the group name is
  `getConversationTitle()`. On Android 11+ the title shown may come from the conversation
  shortcut instead (`ShortcutInfo.getLongLabel()`), and `Ranking.getConversationShortcutInfo()`
  exposes that shortcut. ([NotificationCompat.MessagingStyle](https://developer.android.com/reference/androidx/core/app/NotificationCompat.MessagingStyle),
  [Notification.MessagingStyle](https://developer.android.com/reference/android/app/Notification.MessagingStyle),
  [Ranking](https://developer.android.com/reference/android/service/notification/NotificationListenerService.Ranking))
- **Multiple messages:** a MessagingStyle notification keeps at most
  `MAXIMUM_RETAINED_MESSAGES = 25` messages. Apps update one notification per conversation by
  reposting it with the accumulated messages, so the listener sees the same notification posted
  again and again, each time with the earlier messages included. That is why de-duplication is
  needed. ([Notification.MessagingStyle](https://developer.android.com/reference/android/app/Notification.MessagingStyle),
  [Conversations guide](https://developer.android.com/develop/ui/views/notifications/conversations))
- **Summary notifications:** apps that group notifications must post an extra summary
  notification with `FLAG_GROUP_SUMMARY`, often InboxStyle (`EXTRA_TEXT_LINES`). On Android 7+ the
  system shows the children, not the summary's own text. The system also auto-groups an app's
  notifications when it posts four or more without a group. The summary repeats the children's
  content, so skip it. ([Notification](https://developer.android.com/reference/android/app/Notification),
  [Create a group of notifications](https://developer.android.com/develop/ui/views/notifications/group))
- **Blocked notifications never reach the listener.** If the user has turned off WhatsApp
  notifications (or a WhatsApp channel) in Android settings, the system drops them before posting:
  AOSP logs "Suppressing notification from package ... by user request" and returns early.
  ([NotificationManagerService.java L8773-8779](https://github.com/aosp-mirror/platform_frameworks_base/blob/1cdfff555f4a21f71ccc978290e2e212e2f8b168/services/core/java/com/android/server/notification/NotificationManagerService.java#L8773-L8779))
  Do Not Disturb is different: the notification is still posted, and
  `Ranking.matchesInterruptionFilter()` reports whether DND would block it.
- **Android 15+ OTP redaction:** "Android will stop untrusted apps that implement a
  NotificationListenerService from reading unredacted content from notifications where an OTP has
  been detected." A message containing a one-time code may arrive redacted.
  ([Android 15 behaviour changes](https://developer.android.com/about/versions/15/behavior-changes-all))
- Listeners can't run on low-RAM devices running Android 10 and below, or in a work profile.
  ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService))

### WhatsApp-specific behaviour (*unverified*, check on the phone)

WhatsApp does not document its notification layout. What can be said:

- **Muted chats:** WhatsApp's help centre says that with a muted chat "your device won't alert you
  of incoming notifications" and the unread count still appears in the chat list. It doesn't say
  whether WhatsApp posts a silent notification or none at all. Assume muted chats are **not**
  captured until the phone test shows otherwise.
  ([WhatsApp Help: mute or unmute chats](https://faq.whatsapp.com/694350718331007/?cms_platform=android&locale=en_US))
- **Open chat / app in foreground / read elsewhere:** a listener sees only what the app posts. If
  WhatsApp doesn't notify for the chat on screen, or cancels the notification once the message is
  read on WhatsApp Web or another device, Karen gets nothing, or gets an `onNotificationRemoved`.
  Anything already captured stays in Karen's store.
- Expected shape (from the Android contract above, to confirm): one MessagingStyle notification
  per chat, group chats with the group name as conversation title and per-message senders, plus a
  group summary, plus WhatsApp's occasional ongoing "checking for new messages" / backup
  notifications (already skipped through `onGoing`).

## 2. Does the listener keep running?

### System side: yes, with Android's built-in rebinding

The listener's lifetime belongs to the system, not to Karen's UI:

- AOSP binds enabled listeners with `BIND_AUTO_CREATE | BIND_FOREGROUND_SERVICE |
  BIND_NOT_PERCEPTIBLE | BIND_ALLOW_WHITELIST_MANAGEMENT`, so the system starts Karen's process
  to host the listener even when no activity is open.
  ([NotificationManagerService.java L12661-12667](https://github.com/aosp-mirror/platform_frameworks_base/blob/1cdfff555f4a21f71ccc978290e2e212e2f8b168/services/core/java/com/android/server/notification/NotificationManagerService.java#L12661-L12667))
- **Reboot:** after the user unlocks the phone, `ManagedServices.onUserUnlocked` calls
  `rebindServices`, so an enabled listener comes back without `RECEIVE_BOOT_COMPLETED`.
  ([ManagedServices.java L1074-1077](https://github.com/aosp-mirror/platform_frameworks_base/blob/1cdfff555f4a21f71ccc978290e2e212e2f8b168/services/core/java/com/android/server/notification/ManagedServices.java#L1074-L1077))
  Because this happens at unlock, the app's normal (credential-encrypted) storage is available
  when the listener runs.
- **Process killed:** when the binding dies, the system re-registers the listener after
  `ON_BINDING_DIED_REBIND_DELAY_MS = 10000` (10 s), but only once per outstanding attempt.
  ([ManagedServices.java L107](https://github.com/aosp-mirror/platform_frameworks_base/blob/1cdfff555f4a21f71ccc978290e2e212e2f8b168/services/core/java/com/android/server/notification/ManagedServices.java#L107),
  [L1693-1707](https://github.com/aosp-mirror/platform_frameworks_base/blob/1cdfff555f4a21f71ccc978290e2e212e2f8b168/services/core/java/com/android/server/notification/ManagedServices.java#L1693-L1707))
- After `onListenerDisconnected()` "you will not receive any events", and `requestRebind` is the
  only call allowed then. The package already calls `requestRebind` there, and `MainActivity`
  toggles the component and calls `requestRebind` for the "granted but not bound after reinstall"
  case. ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService))

### Dart side: no, and this is the real gap

- `notification_listener_service` 1.0.0 forwards each notification from the native
  `NotificationListener` as an app-local broadcast. That broadcast is received only by a
  `NotificationReceiver` registered in the plugin's `onListen`, i.e. while a Dart
  `notificationsStream` subscription exists in a running Flutter engine
  (`NotificationListenerServicePlugin.java`, `onListen`; `NotificationListener.java`,
  `handleNotification` → `sendBroadcast`).
- Karen's engine is created by `MainActivity.provideFlutterEngine` and survives swipe-away only
  when `keepAlive` is on, i.e. when background listening (the microphone foreground service) is
  running (`MainActivity.shouldDestroyEngineWithHost`, `background.dart`).
- So notifications are lost:
  - after every reboot until the user opens Karen. Android 14+ also forbids starting a
    `microphone` foreground service from `BOOT_COMPLETED`, so the engine can't be started at boot
    that way ([Android 15 behaviour changes for apps targeting 15](https://developer.android.com/about/versions/15/behavior-changes-15));
  - after a swipe-away while background listening is off;
  - whenever the OEM kills the process. The system rebinds the listener 10 s later, but nothing
    recreates the Dart engine.
- Native capture inside the listener runs whenever the system has the listener bound, which is
  exactly the coverage needed.

### Battery and OEM limits

- App Standby Buckets restrict **jobs, alarms and network** (Restricted bucket: jobs once a day,
  one alarm a day). On Android 13+ the system moves apps into Restricted after 8 days without user
  interaction, unless the user set the app to "unrestricted" in settings. None of the documented
  bucket restrictions mention system-bound listener callbacks, and native capture needs no jobs,
  alarms or network.
  ([App Standby Buckets](https://developer.android.com/topic/performance/appstandby))
- OEMs go further. dontkillmyapp.com scores Huawei, Xiaomi, OnePlus and Samsung worst (5/5), with
  Oppo, Vivo, realme, Motorola and others close behind, because "manufacturers prefer battery life
  over proper functionality of your apps". Xiaomi needs Autostart, battery saver "No
  restrictions", and locking the app in Recents, otherwise recents-clearing kills it. Samsung puts
  unused apps back to sleep after a few days ("3 by default") unless "Put unused apps to sleep" is
  off or the app is under "Never sleeping apps".
  ([dontkillmyapp.com](https://dontkillmyapp.com/), [Xiaomi](https://dontkillmyapp.com/xiaomi),
  [Samsung](https://dontkillmyapp.com/samsung))
- Not established by any primary source: whether a given OEM's "swipe = force-stop" also stops
  the system from rebinding the listener. Treat it as device-specific and test: swipe Karen away,
  wait, send a WhatsApp message, check the store.

## 3. Does the Flutter package expose MessagingStyle data?

**No. A small Kotlin addition is needed.** From the 1.0.0 source:

- `handleNotification` sends only package name, id, `canReply`, `isOngoing`, post time, app icon,
  large icon, `EXTRA_PICTURE`, `EXTRA_TITLE` (cut to 100 chars) and `EXTRA_TEXT` (cut to 500
  chars). It never reads `EXTRA_MESSAGES`, `EXTRA_CONVERSATION_TITLE`,
  `EXTRA_IS_GROUP_CONVERSATION`, the group key, `FLAG_GROUP_SUMMARY`, or the notification `key`.
- `getActiveNotifications` returns id, package, title, content, `onGoing` and post time only.
- `ServiceNotificationEvent` (Dart) has no fields for any of the above.
- 1.0.0 is the latest version on pub.dev (published 2026-06-13).

With only title and text, a group message shows up as a WhatsApp-formatted title/text pair whose
format is undocumented, and several messages collapse into one "latest" line. The sender inside a
group and the earlier messages are not reliably recoverable from Dart.

Kotlin needs `androidx.core` for `NotificationCompat.MessagingStyle`. It is normally already on
the classpath through Flutter/plugins; add `androidx.core:core-ktx` explicitly to
`mobile/android/app/build.gradle(.kts)` if it doesn't resolve. Subclassing the plugin's
`NotificationListener` (public, non-final) keeps `getActiveNotifications` working because
`super.onListenerConnected()` sets its static instance. Note that the plugin's own
`onListenerDisconnected` rebinds `NotificationListener.class`, which is not the subclass, so
override it to `requestRebind` the subclass's component.

## 4. Saving chosen senders' messages safely

- **Where:** internal app-specific storage. "The system prevents other apps from accessing these
  locations, and on Android 10 (API level 29) and higher, these locations are encrypted."
  Don't use external storage.
  ([App-specific storage](https://developer.android.com/training/data-storage/app-specific))
- **Keep it out of cloud backup.** Karen's manifest doesn't set `android:allowBackup`, which
  defaults to `true`. Auto Backup then uploads `getFilesDir()`, databases and shared preferences
  to Google Drive, but always excludes `getNoBackupFilesDir()`, `getCacheDir()` and
  `getCodeCacheDir()`. Put the message database in `noBackupFilesDir`, or add
  `dataExtractionRules` / `fullBackupContent` excludes for it.
  ([Auto Backup](https://developer.android.com/identity/data/autobackup))
- **What to store:** only allowlisted senders/chats; fields = app, chat title, is-group, sender
  name, text, message timestamp, captured-at. No images or icons. De-dup key as above.
- **Retention and control:** cap by age/count, and give the user a "forget saved messages" action.
  These are other people's messages, so keep them on the phone unless the user explicitly asks
  Karen to read them out or send them to the PC.
- **Format:** SQLite (`SQLiteOpenHelper` or `SQLiteDatabase.openOrCreateDatabase` on a path in
  `noBackupFilesDir`) is enough. An append-only JSON-lines file also works at this scale, but
  SQLite makes de-dup and retention queries simpler.

## Open questions for the phone test

1. Does WhatsApp post MessagingStyle with per-message `Person` senders in groups on the user's
   WhatsApp version, and is `EXTRA_CONVERSATION_TITLE` the group name?
2. Does a muted chat post a silent notification or nothing?
3. Is anything posted while the chat is open, and is the notification cancelled when the message
   is read on another device?
4. On the user's phone brand, does swiping Karen from Recents (with background listening off)
   stop capture, and does the listener come back on its own?
