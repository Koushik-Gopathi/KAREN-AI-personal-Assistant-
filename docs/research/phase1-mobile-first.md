# Phase 1, phone first: can each spec run on the Android phone?

Research for the owner's question "We need these 6 specs in mobile first. Is that possible?" (map #6), and the answer to #14 ("How can Karen read Outlook and AUMS from the phone?"). Researched 2026-12-15 against Android, Google, Microsoft and Amrita's own pages. Code facts come from `version-1.1` at `bbdcd8e`.

It builds on, and doesn't repeat:

- #12 / `research/gmail-access` (`docs/research/gmail-access.md`): Gmail API read-only through a Personal-mode OAuth client, written for the laptop.
- #13 / `research/whatsapp-notifications` (`docs/research/whatsapp-notifications.md`): a native Kotlin notification listener that saves allowlisted WhatsApp messages to SQLite.
- `research/phone-performance-battery` (`docs/research/phone-performance-and-battery.md`): battery cost of each feature. It says the always-on wake word is the big cost, not the Phase 1 features.
- `research/phase1-workflow` (`docs/research/phase1-workflow-efficiency.md`): filters and Brain token costs. It made the **laptop** the hub for Gmail, college mail and the portal. This document revisits that because the owner now wants the phone first.

Words like Offer, Deadline, Briefing, Watcher and Brain are used as `GLOSSARY.md` defines them.

## Answer

**Yes for four of the six specs.** Offers, Deadlines, WhatsApp and Gmail can run entirely on the phone, in the Flutter app plus some small native Kotlin. **Outlook and AUMS are "partly"**, and the college decides the rest:

- **Outlook** works on the phone either way. But reading the mailbox itself needs the college's Microsoft 365 tenant to allow user consent, and nobody can check that without the user's account. If the tenant blocks it, Karen can still read the Outlook app's notifications.
- **AUMS** can be read on the phone, but only while the user is signed in through a page in Karen's app. Karen can't refresh it in the background without holding the user's password, and Karen's rule is that she never types passwords.

**The tray (spec 6) is laptop-only by nature, and nothing about it blocks building phone-first.**

| # | Spec | Phone-only? | Android limits that apply | Approach |
|---|---|---|---|---|
| 1 | **Offers** (Yes / Not now, quiet hours 11 PM–7 AM, non-urgent ones in the Briefing, laptop also notified) | **Yes.** The laptop copy is best-effort and needs the laptop to be reachable. | `POST_NOTIFICATIONS` runtime permission (off by default on fresh installs on 13+). At most 3 action buttons. Quiet-hours hold uses inexact timing (Doze defers it). OEM battery killers. | Post a local notification with Yes / Not now buttons, whose `PendingIntent`s go to a Kotlin `BroadcastReceiver`. Karen holds Offers in code during quiet hours and adds non-urgent ones to the phone's own `briefing()` tool. She copies each Offer to the laptop over the existing paired link (`/api/tool`, LAN or Tailscale) when it can be reached. |
| 2 | **Deadlines** (from the user, AUMS, messages; "what's due"; reminder and study-plan Offers) | **Yes** | WorkManager periodic work is 15 minutes minimum. Exact alarms aren't pre-granted on 13+ (`SCHEDULE_EXACT_ALARM`), and `USE_EXACT_ALARM` is limited to alarm-clock and calendar apps. Alarms are cleared on reboot. | Store Deadlines in SQLite on the phone. "What's due" is a query. Make reminders **calendar events with reminders** through `manage_calendar_events`, which is already a dependency, so the calendar app owns the timing and no exact-alarm permission is needed. Study plans use the cloud Brain the phone already calls. |
| 3 | **WhatsApp** from chosen senders | **Yes** (settled in #13) | The listener is bound by the system and rebinds after reboot and process death. The Flutter plugin only delivers to a live engine. OEM killers. Android 15 redacts OTPs. Muted chats post nothing. | Kotlin `NotificationListenerService` subclass, allowlist, SQLite in `noBackupFilesDir` (#13). |
| 4 | **Email: Gmail and Outlook** | **Gmail yes. Outlook partly** (depends on the college tenant) | Periodic checks are at least 15 minutes apart and deferred by Doze and standby buckets. Expedited work has a quota. The notification route sees only what the mail apps choose to notify. | **Gmail:** Gmail API (`gmail.readonly`) with Android's `AuthorizationClient`, triggered by Gmail's own notifications plus a slow periodic catch-up. Fallback: the Gmail app's notifications. **Outlook:** Microsoft Graph `Mail.Read` through MSAL (`msal_auth`), *if* the consent test passes. Fallback: the Outlook app's notifications. [Details](#email-spec-4) |
| 5 | **AUMS** | **Partly** | No background refresh without stored credentials. Session length unknown. Possible OEM killing of any background job. | The user signs in themselves in an in-app WebView. Karen reads the Deadline pages during that session. "Share → Karen" works as an always-available fallback. [Details](#aums-spec-5) |
| 6 | **Karen in the laptop tray** | **No** (laptop by nature) | None on the phone | Unchanged. It doesn't block phone-first. The laptop only needs to accept Offer copies and "answered" messages from the phone. |

**What changes from the laptop-hub plan in `phase1-workflow-efficiency.md`:**

- **The Deadline store, the Offers and the triage Brain call move to the phone.** The laptop becomes a second screen that gets copies.
- **Firebase Cloud Messaging (FCM) is no longer needed for phone Offers**, because the phone makes them itself.
- **The phone gets one more background job:** a slow periodic WorkManager check for mail. Most checks are triggered by events, namely the Gmail and Outlook apps posting a notification, so no timer runs every few minutes.

## Android limits that apply to every spec

1. **Notification permission.** On Android 13+, "notifications are off by default" for a fresh install until the user grants `POST_NOTIFICATIONS`. Karen already declares it in `AndroidManifest.xml`. Before posting, check `areNotificationsEnabled()`. ([Notification runtime permission](https://developer.android.com/develop/ui/views/notifications/notification-permission))
2. **Offer buttons.** "A notification can offer up to three action buttons." Each takes a `PendingIntent`, which can start a `BroadcastReceiver` to do the work in the background, so tapping Yes doesn't have to open the app. `setTimeoutAfter()` can make an Offer expire on its own. ([Create a notification: action buttons](https://developer.android.com/develop/ui/views/notifications/build-notification#Actions))
3. **WorkManager.**
   - The minimum repeat interval for periodic work is 15 minutes. Constraints such as `NetworkType` and `BatteryNotLow` can delay a run or skip it.
   - Expedited one-off work starts at once, but it draws on "a system-level quota" based on the standby bucket. With `OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST` it falls back to ordinary work.

   ([Define work requests](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work))
4. **Alarms and Doze.**
   - Alarms "don't fire when the device is in Doze mode" and are deferred until it exits.
   - Inexact alarms (`set`, `setAndAllowWhileIdle`) never fire early. On Android 12+ they fire within an hour of the trigger time, unless battery saver or Doze is in effect.
   - "By default, all alarms are canceled when a device shuts down", so they must be set again from `RECEIVE_BOOT_COMPLETED`.

   ([Schedule alarms](https://developer.android.com/develop/background-work/services/alarms/schedule))
5. **Exact alarms are not needed, so avoid them.**
   - `SCHEDULE_EXACT_ALARM` "is not pre-granted to fresh installs of apps targeting Android 13", and the user or the system can revoke it.
   - `USE_EXACT_ALARM` is for limited use cases (alarm clock or calendar apps) and is subject to Google Play policy.
   - Android's own list of cases that don't need exact alarms includes "user-specified action that should happen after a specific time": use `setAndAllowWhileIdle()`.

   ([Schedule alarms: exact alarm permission](https://developer.android.com/develop/background-work/services/alarms/schedule))
6. **Standby buckets.** An app that isn't used for a while sinks to rarer buckets, and on Android 13+ it reaches *restricted* after 8 days without interaction. Tapping one of Karen's notifications brings her back to *active*. ([App Standby Buckets](https://developer.android.com/topic/performance/appstandby), also quoted in `phase1-workflow-efficiency.md`)
7. **OEM battery killers.**
   - Xiaomi, Samsung, OnePlus, Oppo, Vivo and Huawei are known to kill background apps unless the user exempts them ([dontkillmyapp.com](https://dontkillmyapp.com/)).
   - Even the `flutter_local_notifications` docs warn that on such phones scheduled notifications may not fire, and that the plugin can't fix it ([pub.dev](https://pub.dev/packages/flutter_local_notifications)).
   - Setup must walk the user through "Unrestricted" battery plus autostart. This is the same advice as #13.
8. **Plugin versions (check before adding).**
   - **`flutter_local_notifications` 23.1.0** (latest) needs Flutter 3.44+ and `compileSdk` 37 ([pub.dev](https://pub.dev/packages/flutter_local_notifications)). Karen builds with Flutter 3.41.4 (per `phone-performance-and-battery.md`). Pin an older release that matches, or post Offer notifications from Kotlin. Kotlin is also what lets the Yes / Not now handler run without starting a Flutter engine.
   - **`workmanager` 0.10.10** runs Dart "in the background, even when your app is closed" ([pub.dev](https://pub.dev/packages/workmanager)). That means starting a Dart isolate for every run. A Kotlin `CoroutineWorker` is lighter for small checks.

## Per spec

### 1. Offers (phone-only: yes)

- **Making the Offer.** The phone now holds the Deadline store and sees WhatsApp, mail and AUMS, so it makes the Offer itself. Posting a local notification costs almost nothing (`phone-performance-and-battery.md`, "Offers shown as phone notifications").
- **Buttons.** Use **Yes** and **Not now** as actions; a third ("Never for this kind") fits within the 3-button limit. The receiver records the answer in SQLite and, for Yes, carries out the step (for example, creating calendar reminders). Anything risky still goes through Karen's normal Confirmation.
- **Quiet hours (11 PM–7 AM).**
  - Karen checks the clock before posting. Held Offers wait in SQLite.
  - At about 7 AM, one inexact alarm (`setAndAllowWhileIdle`) or a WorkManager one-off with an initial delay posts the urgent ones that are still pending.
  - Timing within the hour is fine for this.
- **The Briefing.** The phone already has its own `daily_briefing` tool (`mobile/lib/phone_skills.dart`, `briefing()`). Add "pending non-urgent Offers" and "Deadlines this week" to what it returns.
- **The laptop copy.**
  - The phone already talks to Karen on the laptop: `POST $base/api/tool` with the pairing cookie, over LAN or Tailscale (`mobile/lib/tools.dart`).
  - Add a small laptop endpoint, "show this Offer" / "this Offer was answered". The laptop shows a Windows toast and clears it when the phone reports the answer.
  - If the laptop can't be reached, the phone keeps a small outbox and retries with WorkManager (`NetworkType.CONNECTED`, exponential backoff).
  - This is the only part that needs the laptop, and it is optional.

### 2. Deadlines (phone-only: yes)

- **Where Deadlines come from:**
  - the user telling Karen (a new voice tool);
  - messages (specs 3 and 4), through the batched triage call described in `phase1-workflow-efficiency.md`, now made from the phone (which already has Brain keys in `mobile/lib/config.dart`);
  - AUMS (spec 5).
- **"What's due":** a SQLite query, exposed as a tool and in the Briefing. Use the merge key from the workflow doc, (course or sender, kind, due ±1 day), so the same Deadline from two sources isn't stored twice.
- **Reminder Offers.** On Yes, write a calendar event with reminders through `manage_calendar_events`. Karen already has the package and `READ/WRITE_CALENDAR`. The calendar app then owns the timing, survives reboots, and shows its own alerts, so Karen needs neither exact alarms nor a boot receiver. If the user prefers Karen's own notifications, use inexact `setAndAllowWhileIdle` (re-armed after boot), which is accurate to within about an hour.
- **Study-plan Offers** are a single Brain call from the phone. It's only made after the user says yes, so it costs nothing until then.
- **One gap:** reading PDFs. Shared or downloaded PDFs (circulars, schedules) are read by the laptop today ("reading documents needs Karen on your laptop", `mobile/lib/tools.dart`). Phone-only PDF text extraction would need a Flutter PDF package. That wasn't researched here; it's an open point.

### 3. WhatsApp (phone-only: yes)

Settled in #13. Nothing new here, except that the same Kotlin listener should also watch the Gmail, Outlook and AUMS apps' packages (see below). That way one service, bound by the system, feeds every source.

### 6. Tray (laptop-only)

Laptop-only by nature (#11). It doesn't block phone-first. The only link is the optional laptop copy of Offers (spec 1). That needs the laptop app to accept two messages and to run at sign-in, which #11 already settled.

## Email (spec 4)

### Gmail on the phone

**Facts:**

1. **Android's recommended split.** Use Credential Manager to sign in and `AuthorizationClient` for API scopes. Google says authentication and authorization "must be two separate and distinct flows". ([Authorize access to Google user data](https://developer.android.com/identity/authorization))
2. **No refresh token is needed on the phone.**
   - Google says to call `AuthorizationClient.authorize()` once. "In subsequent sessions, and as long as the granted permissions are not removed by the user", calling it again returns an access token "without any user interaction".
   - Access tokens last one hour.
   - Refresh tokens are for *server* access. Google says not to store them on the device; that path needs `requestOfflineAccess()`, a server auth code and a web client.
   - So the phone never handles a refresh token: it asks `authorize()` for a fresh access token each run. ([same page](https://developer.android.com/identity/authorization#maintain-access))
3. **Setup.**
   - Create an **Android** OAuth client (package name `com.koushik.anvi` plus the signing key's SHA-1) in the Cloud project, and enable the Gmail API.
   - Debug and release keys have different SHA-1s, so register both, or sign debug builds with the release key. ([same page](https://developer.android.com/identity/authorization#set-up-your-google-cloud-console-project))
   - The Flutter `google_sign_in` 7.x plugin wraps this. It offers `authorizationForScopes` (silent, if already granted) and `authorizeScopes` (may need a user gesture). On Android it wants a web client ID as `serverClientId` ([google_sign_in](https://pub.dev/packages/google_sign_in), [google_sign_in_android](https://pub.dev/packages/google_sign_in_android)).
   - Because Karen should fetch from a background worker, calling `Identity.getAuthorizationClient(context).authorize(...)` from a small Kotlin worker avoids depending on a plugin inside a background isolate.
   - **Test** that `authorize()` returns a token without a resolution from a `Worker` context. The docs show it from an activity and don't say it works headless.
4. **Personal mode on the phone is not confirmed.**
   - #12 chose Google's Personal mode, which isn't subject to the "7-day test user token expiration" and needs no verification ([Manage App Audience](https://support.google.com/cloud/answer/15549945)).
   - Google's pages say the onboarding page creates "an OAuth 2.0 client in a single step", but **neither page says which client types (Desktop, Android, Web) a Personal project allows** ([Manage App Audience](https://support.google.com/cloud/answer/15549945), [Verification exceptions](https://developers.google.com/identity/verification/authentication-verification)).
   - If Personal mode can't hold an Android client, a project in External + Testing works, but "authorizations by a test user will expire seven days from the time of consent" (same page). Karen would then post a weekly "tap to reconnect Gmail" notification, because re-consent needs the UI.
5. **Scope.** `gmail.readonly` is a restricted scope (#12). On the phone it is still the narrowest read scope that includes bodies. Use `format=metadata` first and fetch bodies only for messages that pass the filters (`phase1-workflow-efficiency.md`).

**When Karen checks:**

- **Event first.** When the Kotlin listener sees a notification from the Gmail app (`com.google.android.gm`), it enqueues one **expedited** WorkManager job. That job calls `users.history.list` from the saved `historyId` and fetches only new messages.
- **Then a catch-up.** A **periodic** job every 2–3 hours (`CONNECTED`, `BatteryNotLow`) catches anything that didn't notify (for example Promotions, or notifications turned off), and runs once after reboot.
- **Never hold a connection on the phone.** No polling every few minutes and no IMAP IDLE, which `phase1-workflow-efficiency.md` already ruled out.

### Outlook (the college's Microsoft 365 account)

The college account is `…@my.students.amrita.edu`, signed in on Microsoft's login page, and the same credentials open Outlook on the web ([Amrita: University access portals](https://intranet.my.amrita.edu/university-email.html)). So the mailbox lives in Amrita's Microsoft 365 tenant, and **Amrita's tenant settings decide whether Karen may read it.**

**Facts:**

1. **The permission is user-consentable by default.**
   - Graph `Mail.Read` (delegated) "Allows the app to read the signed-in user's mailbox". It shows *Admin consent required: No*. `Mail.ReadBasic` (no body or preview) and `offline_access` are the same. ([Graph permissions reference](https://learn.microsoft.com/en-us/graph/permissions-reference))
   - Microsoft: "by default, a user can consent to allow an app to access their mailbox." ([Configure user consent](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/configure-user-consent))
2. **But the tenant can turn that off, or narrow it to apps Karen can't qualify as.** Admins can:
   - disable user consent entirely; or
   - allow it only "for apps from verified publishers and apps that are registered in your tenant, and only for permissions that you classify as *low impact*" (`microsoft-user-default-low`); or
   - let Microsoft manage it.

   Blocked users can be offered an admin consent request workflow. ([Configure user consent](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/configure-user-consent))
3. **Karen can't be a verified publisher.**
   - Verification needs a verified Microsoft AI Cloud Partner Program account, and an app registered with a work or school account in a tenant tied to it.
   - "Apps that are registered by using a Microsoft account can't be publisher verified."
   - Also, since November 2020, if risk-based step-up consent is on, "users can't consent to most newly registered multitenant apps that *aren't* publisher verified".

   ([Publisher verification](https://learn.microsoft.com/en-us/entra/identity-platform/publisher-verification-overview))
4. **Registering the app.**
   - It needs an Entra tenant and at least the Application Developer role. Microsoft's guide also lists "an Azure account that has an active subscription" ([Register an app](https://learn.microsoft.com/en-us/entra/identity-platform/quickstart-register-app)).
   - Member users of a tenant can "register (create) new applications" by default, but admins can set **Register applications** to **No** ([Default user permissions](https://learn.microsoft.com/en-us/entra/fundamentals/users-default-permissions)).
   - So there are two routes: (a) register Karen *inside Amrita's tenant* with the student account, if allowed. That is the one route the "verified publishers… and apps registered in your tenant" policy can admit, though only if Mail.Read is classified low impact. Or (b) register her in a tenant of the user's own as multitenant, which then needs Amrita's consent policy to allow unverified apps.
5. **Android sign-in.**
   - `msal_auth` 3.5.3 (verified publisher aubergine.co) wraps the native MSAL library. It uses a redirect URI `msauth://<package>/<base64 signature hash>` registered under the Android platform.
   - Its `acquireTokenSilent` "uses the refresh token from the cached account" in the background, and throws `MsalUiRequiredException` when the user must sign in again.
   - It can use Microsoft Authenticator as a broker. ([msal_auth](https://pub.dev/packages/msal_auth))
6. **How long a sign-in lasts.**
   - Refresh tokens for public clients last **90 days** and replace themselves on every use.
   - A user's own password change revokes password-based tokens, and admins can revoke all of them.

   ([Refresh tokens](https://learn.microsoft.com/en-us/entra/identity-platform/refresh-tokens)) Amrita's Conditional Access may force earlier sign-ins; that isn't knowable from outside.
7. **IMAP with OAuth (XOAUTH2) has no advantage.**
   - It still needs an Entra app registration and the user's consent to `https://outlook.office.com/IMAP.AccessAsUser.All`. That is "the same access to mailboxes as the signed-in user", i.e. read *and write* ([Authenticate IMAP with OAuth](https://learn.microsoft.com/en-us/exchange/client-developer/legacy-protocols/how-to-authenticate-an-imap-pop-smtp-application-by-using-oauth), [Graph permissions reference](https://learn.microsoft.com/en-us/graph/permissions-reference)).
   - So the same tenant gate applies, with a broader scope than `Mail.Read`.
8. **Basic auth (password / app password) is gone for good.** "Basic authentication is now disabled in all tenants". Since the end of 2022, "no one (you or Microsoft support) can re-enable" it. That "also prevents the use of app passwords". POP and IMAP need OAuth. ([Deprecation of Basic authentication](https://learn.microsoft.com/en-us/exchange/clients-and-mobile-in-exchange-online/deprecation-of-basic-authentication-exchange-online))

### The simplest phone-only option: reading the mail apps' notifications

Karen's notification listener (#13) can also accept the Gmail app (`com.google.android.gm`) and the Outlook app (`com.microsoft.office.outlook`).

**What a notification carries** ([Notification](https://developer.android.com/reference/android/app/Notification)):

| Extra | What it holds |
|---|---|
| `EXTRA_TITLE` | The title, usually the sender |
| `EXTRA_TEXT` | "The main text payload" |
| `EXTRA_BIG_TEXT` | The expanded `BigTextStyle` text |
| `EXTRA_TEXT_LINES` | One line per message when several are bundled in `InboxStyle` |
| `EXTRA_SUB_TEXT` | A third line (often the account) |
| `FLAG_GROUP_SUMMARY` | Marks a group summary, which repeats its children's content |

**Limits:**

- **Neither Gmail nor Microsoft documents its notification layout.** Expect sender, subject and a snippet at most, never the full body. Check it on the phone.
- **Only what the app notifies about:**
  - Gmail notifies for the Primary inbox by default. It can be set to "High priority only" or to per-label notifications ([Gmail Help](https://support.google.com/mail/answer/1075549?co=GENIE.Platform%3DAndroid)).
  - For Outlook, "by default, notifications will only appear for new messages in the Focused Inbox". It can be set to All, Focused only or Favourite People ([Microsoft Support](https://support.microsoft.com/office/why-don-t-i-get-new-message-notifications-8f1b83d5-c3ac-409f-9dbb-83668d1b01b2)).
- **Intune may hide the content.** If Amrita applies an Intune app protection policy to Outlook, "Org data notifications" can be set to **Block org data**, so the notification says only "You have new mail", or to **Block** ([Intune Android app protection settings](https://learn.microsoft.com/en-us/intune/intune-service/apps/app-protection-policy-settings-android)). The default is Allow.
- **Missed messages are gone.** Notifications the user blocked never reach a listener (#13). If the phone was off or Karen was killed, the listener never sees those messages: there is no catch-up.
- **Plugin truncation.** The Flutter plugin cuts text at 500 characters (#13). The Kotlin listener avoids that.

**Verdict:** it's zero-setup, needs no tenant permission and is event-driven. But it's a partial view, good enough to spot "Assignment 3 due Friday" in a subject line and make an Offer that opens the mail. It's also the right **trigger** for the API routes above.

### Recommendation per provider

| Provider | Recommended | Fallback |
|---|---|---|
| **Gmail** | **Gmail API, `gmail.readonly`, through Android `AuthorizationClient`** (Kotlin worker). Triggered by Gmail-app notifications, plus a catch-up every 2–3 hours. Use a Personal-mode project if it accepts an Android client; otherwise External + Testing with a weekly one-tap reconnect. | **Gmail-app notifications** through the listener (sender, subject, snippet). |
| **Outlook (Amrita M365)** | **Microsoft Graph `Mail.Read` + `offline_access` through MSAL (`msal_auth`)**, *if the consent test in the checklist passes*. Use a delta query on the Inbox, triggered by Outlook-app notifications, plus the same slow catch-up. | **Outlook-app notifications** through the listener. Build this first: it's almost free once the WhatsApp listener exists, and it works whatever Amrita's settings are. |

Don't use IMAP with XOAUTH2 for Outlook (same consent gate, wider scope) or app passwords (impossible).

## AUMS (spec 5)

### What is public

1. **Login addresses, one per campus group.** All are Apereo CAS pages at `https://<host>/cas/login?service=https://<host>/aums/Jsp/Core_Common/index.jsp` ([amrita.edu/aums](https://www.amrita.edu/aums/)):

   | Campus group | Host |
   |---|---|
   | Amritapuri | `aumsam.amrita.edu` |
   | Bengaluru | `aumsblr.amrita.edu` |
   | Coimbatore | `aumscb.amrita.edu` |
   | Kochi and Faridabad | `aumsaims.amrita.edu` |
   | Chennai, ASAS Kochi, B-Schools, Mysuru, Amaravati | `aumscn.amrita.edu` |

   AUMS uses its own username (usually the registration number) and password, separate from the Microsoft account ([University access portals](https://intranet.my.amrita.edu/university-email.html)).
2. **The login page itself.** Read on 2026-12-15 from the public pages of `aumscb` and `aumsam` only. No sign-in was attempted.
   - The form posts `username`, `password` and CAS's hidden `execution` and `_eventId` fields.
   - **There is no CAPTCHA and no OTP field on the page.**
   - The "Remember Me" and "public workstation" checkboxes exist in the HTML but are **commented out**, so the long-term login option isn't offered.
   - The server answers as `Apache-Coyote/1.1` (Tomcat) and sets a `JSESSIONID` cookie with no expiry (a session cookie) on `/cas`.
   - The page links "Can't access your account?" (`/aums/ForgotPassword.jsp`).
   - **Whether a second step (OTP) follows a correct password can't be known without signing in.**
3. **No official API.** Amrita's AUMS page describes the modules (admission, academics, examination, …) and gives login links, but no API or developer access ([amrita.edu/aums](https://www.amrita.edu/aums/)). None was found elsewhere on amrita.edu.
4. **The official app.**
   - **Android:** Google Play lists **"AUMS" by Amrita Technologies** (`edu.amrita.aumsapp_aims.twa`), 10K+ downloads, updated **17 Aug 2024**. For students it lists course registration, marks, attendance, scholarships, fee receipts, leave and dues. **It doesn't list assignments, Deadlines or notifications.** ([Play listing](https://play.google.com/store/apps/details?id=edu.amrita.aumsapp_aims.twa))
   - The `.twa` suffix suggests a Trusted Web Activity, a wrapper around the AUMS website. That is an inference from the name, not stated by Amrita.
   - **iOS:** the listing (Amrita Enterprises) mentions "instant notifications and updates" ([App Store](https://apps.apple.com/app/aums/id6502289349)).
   - **History:** an Android app was first announced in 2016 ([amrita.edu news](https://www.amrita.edu/news/amrita-vishwa-vidyapeetham-launches-aums-app-for-students/)).
5. **Policy on automated access.**
   - The Kochi campus ICTS Acceptable Use Policy covers all users of Amrita computing resources.
   - It forbids using another person's account and asks users to protect their passwords.
   - Its one sentence on automation forbids "automated processes to gain technical advantage over others" in the community.
   - It says nothing specific about bots, scraping or third-party apps. ([Kochi ICTS AUP](https://intranet.kh.amrita.edu/icts/Acceptable%20Use%20Policy.html))
   - The Coimbatore "Amritanet IT Policy" PDF ([link](https://intranet.cb.amrita.edu/sites/default/files/Amritanet_IT_Policy_0.pdf)) couldn't be text-extracted here. Read it before building option (b).
   - No AUMS-specific terms of use appear on the login page; its only policy link is "Payment Policy".

### Ways Karen could get Deadlines from AUMS on the phone

| | How | Keeps Karen's "never types passwords" rule? | How long access lasts | What breaks | Verdict |
|---|---|---|---|---|---|
| **(a) In-app WebView, user signs in** | Karen opens the campus CAS URL in a WebView. The **user** types the roll number and password, or uses their password manager. Karen then loads the pages that hold Deadlines and reads them (DOM through `evaluateJavascript`), during that session. Android's `CookieManager.getCookie(url)` returns the session cookies, so Karen's own HTTP client can reuse them while the session lives ([CookieManager](https://developer.android.com/reference/android/webkit/CookieManager)). | **Yes** | **Unknown without signing in.** The cookies seen are session cookies and Remember Me is switched off, so expect hours, not weeks. CAS's own docs use an 8-hour hard limit with a 2-hour sliding window as their example policy ([CAS TGT policies](https://apereo.github.io/cas/7.3.x/ticketing/Configuring-Ticket-Expiration-Policy-TGT.html)), but AUMS's settings and its app's own session timeout aren't public. | Page layout changes break parsing. A session that expires mid-read needs the user again. Background refresh is impossible once it expires. | **Recommended**, as a user-started "Check AUMS" step |
| **(b) Stored credentials, Karen signs in herself** | Roll number and password in `flutter_secure_storage`. 11.2.0 encrypts with keys kept in the Android Keystore and warns that Google Drive backups can break decryption unless `allowBackup` is off or its files are excluded ([flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage)). A WorkManager job posts the CAS form 2–3 times a day. | **No.** It breaks the rule. | Until the password changes, as long as there is no OTP step (unknown) | A hidden OTP step, CAPTCHA added later, or lockouts after failed logins. Karen holds a long-lived campus password. Grey area under the AUP's automation clause. | Not recommended unless the user changes the rule on purpose |
| **(c) The official app's notifications** | The listener watches `edu.amrita.aumsapp_aims.twa`. | Yes | As long as the app is signed in | The Play listing advertises no notifications and no Deadline features. A web wrapper may post none at all. | Add later only if the user sees it notify about assignments |
| **(d) User shares pages to Karen** | Karen already accepts **Share → Karen** for `text/*` and `application/*` (PDF) (`AndroidManifest.xml` intent filters). The user shares a page, a screenshot or a PDF from AUMS or a browser. | Yes | Always works | Manual. PDF text is read on the laptop today (see spec 2). | **Keep as the fallback** |

### Recommendation

**Use (a) with (d) as the fallback.**

- Karen shows a **"Check AUMS"** action: in the app, as a Briefing line, or as an occasional Offer ("Check AUMS for new Deadlines?").
- Tapping it opens the campus login in a WebView. The user signs in. Karen reads the Deadline pages, stores new or changed rows (hashing rows as in `phase1-workflow-efficiency.md`, so unchanged rows cost no Brain call), and closes the WebView.
- While the session is still alive, Karen may re-read on her own (for example on the next app open) and stop as soon as she sees the login page again.
- Nothing ever stores or types the password.

**Trade-off:** AUMS Deadlines are only as fresh as the last time the user tapped "Check AUMS". In return, Karen keeps her password rule, makes no unattended logins to a university system, and needs no background job for AUMS at all.

If the user later wants fully automatic AUMS checks, that is option (b), which needs a deliberate change to Karen's password rule. First check the second-step question in the checklist and the Coimbatore IT policy.

## Checklist for the user (only your accounts can answer these)

**Outlook / Microsoft 365**

1. **Can you register an app in Amrita's tenant?** Sign in at [entra.microsoft.com](https://entra.microsoft.com) with the college account and go to **App registrations → New registration**. If it's blocked, note the message.
2. **Will Amrita let you consent to Mail.Read?**
   - Register a test app: public client, Android redirect for `com.koushik.anvi`, permissions `Mail.Read` + `offline_access`. Register it in Amrita's tenant if step 1 worked, otherwise in your own tenant as multitenant.
   - Sign in to it with the college account.
   - A consent screen means it works. **"Need admin approval"** means user consent is blocked; you may see a "request approval" form.
3. **Does the Outlook app show message previews?** Look at a new-mail notification on the phone. Then check Outlook → Settings → Notifications → Mail, and set it to "All" if you want more than Focused.

**Gmail**

4. **Does Personal mode allow an Android client?** In the Personal-mode Cloud project from #12, open **Clients → Create client** and see whether **Android** is offered.

**AUMS**

5. **Which campus host do you sign in on?** It's one of the five above.
6. **Is there a second step?** After the password, does AUMS ask for an OTP or anything else?
7. **Where do Deadlines appear?** Write down the menu path to assignments, exams and other dates in AUMS (or "Amrita Vidya" inside it), and whether they show as a table with a due-date column.
8. **How long does a session last?**
   - Sign in in a browser, note the time, leave it idle, and reload a page every 30 minutes. Note when you land on the login page again.
   - Repeat once with activity every 20 minutes, to see whether there's a sliding timeout or a hard limit.
9. **Does the AUMS app ever notify?** Do you ever get notifications from it, and do they mention assignments or exams?

**Phone**

10. **Battery settings:** set Karen to **Unrestricted** battery and allow autostart (per [dontkillmyapp.com](https://dontkillmyapp.com/) for your phone's brand).

## Open points to test on the phone

- Does `AuthorizationClient.authorize()` return a token without UI when called from a WorkManager worker?
- Does `msal_auth`'s `acquireTokenSilent` work in a background isolate? If not, call MSAL from Kotlin.
- What do the Gmail and Outlook notifications actually contain (title, text, big text, text lines, group summaries) on this phone?
- Does the AUMS session cookie survive Karen being swiped away? Session cookies have no expiry, and WebView may drop them when the process dies.
- Which `flutter_local_notifications` version builds with Flutter 3.41.4, or whether to post Offers from Kotlin.
- Phone-only PDF text extraction (spec 2), not researched here.

## Sources

Android:

- [Notification runtime permission](https://developer.android.com/develop/ui/views/notifications/notification-permission)
- [Create a notification](https://developer.android.com/develop/ui/views/notifications/build-notification)
- [Notification (reference)](https://developer.android.com/reference/android/app/Notification)
- [Define work requests](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work)
- [Schedule alarms](https://developer.android.com/develop/background-work/services/alarms/schedule)
- [App Standby Buckets](https://developer.android.com/topic/performance/appstandby)
- [CookieManager](https://developer.android.com/reference/android/webkit/CookieManager)
- [Authorize access to Google user data](https://developer.android.com/identity/authorization)

Google:

- [Manage App Audience](https://support.google.com/cloud/answer/15549945)
- [Verification exceptions](https://developers.google.com/identity/verification/authentication-verification)
- [Gmail Help: notifications on Android](https://support.google.com/mail/answer/1075549?co=GENIE.Platform%3DAndroid)

Microsoft:

- [Graph permissions reference](https://learn.microsoft.com/en-us/graph/permissions-reference)
- [Configure user consent](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/configure-user-consent)
- [Publisher verification](https://learn.microsoft.com/en-us/entra/identity-platform/publisher-verification-overview)
- [Register an app](https://learn.microsoft.com/en-us/entra/identity-platform/quickstart-register-app)
- [Default user permissions](https://learn.microsoft.com/en-us/entra/fundamentals/users-default-permissions)
- [Refresh tokens](https://learn.microsoft.com/en-us/entra/identity-platform/refresh-tokens)
- [IMAP/POP/SMTP with OAuth](https://learn.microsoft.com/en-us/exchange/client-developer/legacy-protocols/how-to-authenticate-an-imap-pop-smtp-application-by-using-oauth)
- [Deprecation of Basic authentication](https://learn.microsoft.com/en-us/exchange/clients-and-mobile-in-exchange-online/deprecation-of-basic-authentication-exchange-online)
- [Intune Android app protection settings](https://learn.microsoft.com/en-us/intune/intune-service/apps/app-protection-policy-settings-android)
- [Outlook notifications](https://support.microsoft.com/office/why-don-t-i-get-new-message-notifications-8f1b83d5-c3ac-409f-9dbb-83668d1b01b2)

Packages:

- [flutter_local_notifications](https://pub.dev/packages/flutter_local_notifications)
- [workmanager](https://pub.dev/packages/workmanager)
- [google_sign_in](https://pub.dev/packages/google_sign_in)
- [google_sign_in_android](https://pub.dev/packages/google_sign_in_android)
- [msal_auth](https://pub.dev/packages/msal_auth)
- [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage)

Amrita:

- [AUMS page](https://www.amrita.edu/aums/)
- [University access portals](https://intranet.my.amrita.edu/university-email.html)
- [Kochi ICTS AUP](https://intranet.kh.amrita.edu/icts/Acceptable%20Use%20Policy.html)
- [AUMS on Google Play](https://play.google.com/store/apps/details?id=edu.amrita.aumsapp_aims.twa)
- [AUMS on the App Store](https://apps.apple.com/app/aums/id6502289349)
- [2016 app announcement](https://www.amrita.edu/news/amrita-vishwa-vidyapeetham-launches-aums-app-for-students/)

Other:

- [CAS TGT expiration policies](https://apereo.github.io/cas/7.3.x/ticketing/Configuring-Ticket-Expiration-Policy-TGT.html)
- [dontkillmyapp.com](https://dontkillmyapp.com/)
