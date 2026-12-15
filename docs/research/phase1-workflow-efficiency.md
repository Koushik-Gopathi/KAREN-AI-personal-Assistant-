# Phase 1 workflow: least phone battery, fewest Brain tokens

Research for map #6 (Phase 1). It covers the open map item "how often she checks each source, and what that costs per day on the paid Brain", and it touches tickets #7 to #14. Researched 2026-12-15 against Android, Google, Microsoft, Anthropic, Groq and OpenRouter docs and price pages. Prices change, so check them again before building.

Words like Brain, Watcher, Offer, Briefing and Deadline are used as `GLOSSARY.md` defines them.

Out of scope: how today's phone features (the always-on microphone service, the wake word and so on) affect battery. That is covered separately on branch `research/phone-performance-battery` (`docs/research/phone-performance-and-battery.md`), which wasn't pushed yet when this was written. What WhatsApp's notifications contain is #13's question, covered on `research/whatsapp-notifications`.

## Recommended workflow (one screen)

```
 PHONE (capture only, no Brain calls)            LAPTOP (the hub: filtering, Brain, Deadlines, Offers)
 ------------------------------------            -----------------------------------------------------
 WhatsApp notification posted                    Gmail:   users.history.list from the saved historyId,
   |  NotificationListenerService (event,                 every 10 min while awake + on wake from sleep
   |  native Kotlin, no Flutter engine)          College: Graph delta query (deltaLink) or IMAP, same rhythm
   v                                             Portal:  2-3 checks a day (before the Briefing, midday, evening)
 F1 package == com.whatsapp, not ongoing              |  only rows that changed since the last check
 F2 chat/sender on the user's allow-list (#7)         v
 F3 dedupe: hash(chat, sender, text)             F1 skip Promotions/Social/Forums labels, skip own mail
   v                                             F2 sender/domain allow-list (professors, college, portal)
 small SQLite queue on the phone                 F3 dedupe by message id / content hash; cursor per source
   |                                             F4 keyword + date regex => "candidate"
   +-- looks urgent ("today", "now", "cancel")      |
   |     -> send now (expedited work)               v
   +-- otherwise -> one batch every ~30-60 min   TRIAGE: one batched call, small model, strict JSON schema
         (WorkManager, needs network)               {id, kind: deadline|important|ignore, due, title, urgency}
   |                                                |  no chat history, no tools, text cut to ~600 chars
   +------------- HTTPS to laptop -------------->   v
                                                 Deadline store: merge by (course, kind, due date)  (#9)
                                                    v
                                                 OFFER: template text from the JSON (no Brain call);
                                                        Brain drafts only when prose is needed (a reply)
                                                    v
                                                 urgent + 7 AM-11 PM -> Windows toast + FCM to phone (#10)
                                                 otherwise           -> held for the 7 AM Briefing
```

The ideas behind it:

1. **Event-driven on the phone, scheduled on the laptop.** The phone never polls anything. Android calls the notification listener when WhatsApp posts, and the phone only forwards what passed its filters, in batches. Everything that has to poll (Gmail, college mail, the portal) runs on the laptop, which has no battery problem while plugged in and simply catches up when it wakes.
2. **Most messages never reach a Brain.** Allow-lists, dedupe, cursors and regexes are free. A rough guess (see the estimate below) is that **5-10%** of incoming messages reach the Brain.
3. **One small, stateless, batched call per batch.** Background work doesn't need Karen's chat system prompt, the 12 tool schemas (about 3,000 tokens in `main.py`) or the conversation history.
4. **Offers about Deadlines are filled-in templates.** The Brain's JSON already says what and when, so writing "DBMS assignment due Fri 5 PM. Set reminders?" costs no tokens.

With these, a typical student day costs **about 18k input and 5k output tokens**: $0 on Groq's free plan, under half a US cent a day on Claude Haiku 5.5. Sending every message to the chat Brain one by one would cost about **$1.70 a day** on Haiku 4.5 (see [Cost estimate](#cost-estimate)).

## Stage 1: capture, per source

### WhatsApp (phone): event-driven through the notification listener

- **What Android provides.** `NotificationListenerService` is bound by the system, and its `onNotificationPosted` callback lets an app "learn about new notifications as they are posted by apps". The service is declared with `BIND_NOTIFICATION_LISTENER_SERVICE`, and the user grants access in settings. It should wait for `onListenerConnected()`. After `onListenerDisconnected()`, "you will not receive any events" and only `requestRebind()` may be called. Listeners can't be bound on low-RAM devices running Android Q or older. ([NotificationListenerService](https://developer.android.com/reference/android/service/notification/NotificationListenerService))
  Karen already does this through the `notification_listener_service` Flutter plugin (`mobile/lib/phone_skills.dart`). That code keeps the last 60 notifications in a Dart list and reads them only when asked.
- **Why this is the battery-cheap path.** There is no polling: work happens only when WhatsApp posts. WhatsApp's own push connection has already woken the device to post the notification.
- **Recommendation: capture and filter in native Kotlin inside the listener service, not in Dart.** The plugin's page doesn't say whether events arrive when no Flutter engine is running ([pub.dev: notification_listener_service](https://pub.dev/packages/notification_listener_service)). Today Karen keeps a cached Flutter engine alive (`MainActivity.kt`, `keepAlive`) partly so the stream keeps flowing. A small Kotlin filter (package, allow-list, hash, write to SQLite) needs no Dart VM, and Dart can read the queue later.
  *Not published:* how much battery a Flutter engine kept alive costs compared with a native service. **Measure it** with `adb shell dumpsys batterystats --reset`, a day of normal use, then `adb shell dumpsys batterystats com.koushik.anvi`, once for each design. The other research branch covers this measurement for today's features.
- **Doze and network.** In Doze the system "suspends network access", ignores wake locks and doesn't run JobScheduler or WorkManager jobs until a maintenance window ([Doze and App Standby](https://developer.android.com/training/monitoring-device-state/doze-standby)). The docs don't say whether listener callbacks are held back in Doze. Either way, Karen must expect that **a send right after capture can fail**, so the queue has to be durable and retried. Test with `adb shell dumpsys deviceidle force-idle` (same page).
- **Don't add a foreground service for capture.** Android says not to start a foreground service "just to prevent the system from determining that your app is idle" (same page). The listener is already a bound system service.

### Sending the phone's queue to the laptop

- Every new connection wakes the radio. On the representative 3G timings in Android's docs, each transfer keeps it drawing power for "at least 18 seconds". One bundled transfer a minute leaves the radio idle 40 seconds of every minute, while three small ones keep it on continuously. Android's advice is to "queue a set of network requests and process them together". ([Optimize network access](https://developer.android.com/training/connectivity/network-access-optimization), [Minimize the effect of regular updates](https://developer.android.com/develop/connectivity/minimize-effect-regular-updates))
- WorkManager periodic work can't repeat more often than every **15 minutes**. Constraints (network type, battery not low, charging, idle) can delay a run or skip it. Expedited work starts at once, but it uses a quota based on the app's standby bucket. ([Define work requests](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work))
- So: a **periodic WorkManager job (30-60 min, `CONNECTED` network)** flushes the queue. An **expedited one-off job** runs only when a captured message matches the "urgent" regex. If the laptop can't be reached (LAN and Tailscale both down), keep the queue and retry with backoff (minimum 10 s, exponential by default, same page).
- **Standby buckets:** jobs in the *restricted* bucket run "once per day in a 10-minute batched session". On Android 13+, an app enters that bucket after 8 days without user interaction ([App Standby Buckets](https://developer.android.com/topic/performance/appstandby)). Tapping one of Karen's notifications puts her back in the *active* bucket (same page). Answered Offers therefore keep her healthy, but a week with no Offers and no use could slow the flush to once a day. The fix is for the user to mark Karen "unrestricted" in battery settings, which also exempts her from that bucket (same page). Karen already asks for this when the background microphone is turned on (`mobile/lib/background.dart`).

### Gmail (laptop): incremental sync with `history.list`, push later if needed

#12 settled on the Gmail API with `gmail.readonly` ([gmail-access.md](https://github.com/Koushik-Gopathi/KAREN-AI-personal-Assistant-/blob/research/gmail-access/docs/research/gmail-access.md)).

| Option | How it works | Cost and setup | Verdict |
|---|---|---|---|
| `users.history.list` polling | Save the last `historyId`. Ask for changes after it with `historyTypes=messageAdded` and `labelId=INBOX`. History is "typically available for at least one week". An old id returns 404, and then Karen does a full sync. ([Sync guide](https://developers.google.com/workspace/gmail/api/guides/sync), [history.list](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.history/list)) | 2 quota units a call, limit 6,000 units per user per minute ([quota](https://developers.google.com/workspace/gmail/api/reference/quota)). Every 10 min for 16 waking hours is about 100 calls, 200 units, a day. No extra setup. | **Use first.** The laptop catches up after sleep from the saved id. |
| `users.watch` + Pub/Sub | Gmail publishes `{emailAddress, historyId}` to a Pub/Sub topic. Karen still calls `history.list`. `watch` must be renewed at least every 7 days (Google recommends daily). Notifications can be "delayed or dropped", so Google says to fall back to `history.list` anyway. A pull subscription works with no public URL. ([Push notifications](https://developers.google.com/workspace/gmail/api/guides/push)) | A Cloud project with a topic, granting `gmail-api-push@system.gserviceaccount.com` the right to publish. 10 GiB a month is free ([Pub/Sub pricing](https://cloud.google.com/pubsub/pricing)). The page ties the free tier to a billing account and doesn't say whether one is required. | Later, only if 10-minute latency is too slow. It still needs the polling fallback. |
| IMAP IDLE (the #12 fallback) | One open connection. RFC 2177 says to re-issue IDLE "at least every 29 minutes". ([RFC 2177](https://www.rfc-editor.org/rfc/rfc2177)) | Full mailbox scope, app password | Only if the API route fails. **Never on the phone**: Android's docs say to use FCM's shared connection rather than keeping your own ([Doze](https://developer.android.com/training/monitoring-device-state/doze-standby)). |

Fetch cheaply:
- `messages.get` costs 20 units, or 60 with `format=full`, `raw` or `html` ([quota](https://developers.google.com/workspace/gmail/api/reference/quota)).
- `format=metadata` "returns only email message ID, labels, and email headers", and `metadataHeaders` limits which headers come back ([Format](https://developers.google.com/workspace/gmail/api/reference/rest/v1/Format), [messages.get](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages/get)).
- So fetch metadata (From, Subject, Date) first, and get the full body only for messages that pass the filters.
- The Message resource also has `snippet`, "a short part of the message text" ([Message](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages)). Check whether `format=metadata` returns it; the Format page doesn't say.

### College email (laptop): depends on #8

- **Microsoft 365:** a Graph **delta query** on the Inbox returns only changes since the saved `@odata.deltaLink`. `changeType=created` limits it to new mail, and `$select` limits the fields ([Delta query for messages](https://learn.microsoft.com/en-us/graph/delta-query-messages)). Select `subject,from,receivedDateTime,bodyPreview,internetMessageId`; `bodyPreview` is "the first 255 characters of the message body" ([message resource](https://learn.microsoft.com/en-us/graph/api/resources/message)). That is usually enough for triage without downloading the body. Whether the college lets a personal app sign in is #14's question.
- **Other servers:** IMAP on the laptop, keeping the highest UID seen as the cursor. If only the web page works, read it on the portal's schedule below.

### College portal (laptop): a few scheduled checks

- Portals don't push. Nothing official says how often to check, and it depends on the portal (#8, #14). Deadlines are usually posted days ahead, so **2-3 checks a day** is enough: just before the 7 AM Briefing, midday and early evening, plus whenever the user asks.
- If the portal sends `ETag` or `Last-Modified`, send `If-None-Match` or `If-Modified-Since`. An unchanged page then comes back as `304 Not Modified` with no body ([RFC 9110 §13.1](https://www.rfc-editor.org/rfc/rfc9110#section-13.1), [§15.4.5](https://www.rfc-editor.org/rfc/rfc9110#section-15.4.5)).
- Otherwise, pull out the assignments or exams table and hash each row. Only new or changed rows go to the Brain.
- Many portals publish dates in structured form. If a row already has a due date, **a parser is enough and no Brain call is needed**.

### Getting Offers to the phone

- **For notifications the user must see promptly, use FCM `RemoteNotification` messages.** They "bypass any battery-saving measures and are delivered without delay" ([FCM v2 message types](https://firebase.google.com/docs/cloud-messaging/send/v2-api)).
- Android's Doze checklist says to use FCM where possible and to put enough in the payload "so subsequent network access is unnecessary" ([Doze](https://developer.android.com/training/monitoring-device-state/doze-standby)). FCM is "a single, persistent connection" shared by all apps ([same page](https://developer.android.com/training/monitoring-device-state/doze-standby#using_fcm)). FCM is a no-cost Firebase product ([Firebase pricing](https://firebase.google.com/pricing)).
- **Use `BackgroundSync` for "answered on the laptop, remove it on the phone".** These messages can be "batched or delayed" (same FCM page). An app may suppress at most 25% of its `RemoteNotification` messages in the background, so don't use `RemoteNotification` for silent syncs.
- **The alternative, the phone polling the laptop for Offers, is the pattern Android's docs advise against.** A request "every 15 seconds can keep the mobile radio on continuously" ([regular updates](https://developer.android.com/develop/connectivity/minimize-effect-regular-updates)).
- **Quiet hours are enforced on the laptop.** Offers made between 11 PM and 7 AM, and all non-urgent ones, are held for the Briefing, so the phone isn't woken at night at all.

## Stage 2: free filters before any Brain call

Apply these in order, cheapest first. Each stage keeps a **count** (not the text) so the pass rates below can be measured instead of guessed.

| # | Filter | WhatsApp (phone) | Gmail / college mail (laptop) | Portal |
|---|---|---|---|---|
| F0 | Cursor: only new items | last-seen time per chat | `historyId` / `deltaLink` / IMAP UID | row hash |
| F1 | Source noise | `com.whatsapp` only, skip ongoing and group-summary notifications, skip Karen's own | skip `CATEGORY_PROMOTIONS`, `CATEGORY_SOCIAL`, `CATEGORY_FORUMS` labels ([labels](https://developers.google.com/workspace/gmail/api/guides/labels)), skip mail sent by the user | n/a |
| F2 | Allow-list (#7) | chats and senders the user picked: class groups, professors, CR | sender or domain list: college domain, professors, portal sender | n/a (already scoped) |
| F3 | Dedupe | hash of (chat, sender, normalised text). WhatsApp re-posts earlier lines in updated notifications (#13). | Gmail message id, Graph `internetMessageId` (the same mail can arrive in both inboxes) | row hash |
| F4 | Candidate regex | deadline words (`exam`, `test`, `quiz`, `assignment`, `submit`, `due`, `deadline`, `last date`, `viva`, `record`, `internal`, `fee`, `cancel`, `postponed`, `reschedul`), date and time patterns (`\b\d{1,2}[/.-]\d{1,2}\b`, `\b\d{1,2}(st|nd|rd|th)?\s+(jan|feb|…)`, `today|tomorrow|tonight|mon(day)?…`, `\b\d{1,2}(:\d{2})?\s*(am|pm)\b`). Add Telugu and Hindi words if the user's groups use them. | same, on subject + `bodyPreview` / snippet | parser first; regex only on free text |
| F5 | Trim | cut to about 600 characters | strip quoted replies and signatures, cut to about 600 characters | changed rows only |

Messages that fail **F4** but come from an allow-listed **person** (not a group) can still count as "important messages" (#7). Send them to triage with a lower urgency instead of dropping them; that choice belongs to #7.

**How many messages reach the Brain?** No source publishes this, because it depends on the user's groups and inbox. The working assumption below is that about **5-10% of incoming messages** pass F0-F4. **How to measure it:** log the per-stage counts for 7 days with no text, then tune the regex and allow-list until false alarms (an Offer the user dismisses with "never for this kind", #10) are rare.

## Stage 3: understanding with the fewest tokens

1. **Two steps, only the first one always runs.**
   - *Triage* uses a small, cheap model with a **strict JSON schema**. Groq supports `strict: true` on `openai/gpt-oss-20b` and `-120b`. In strict mode the output "never errors or produces invalid JSON" ([Groq structured outputs](https://console.groq.com/docs/structured-outputs)). OpenRouter supports `response_format: json_schema`. Set `require_parameters: true` there so requests only go to endpoints that enforce it ([OpenRouter structured outputs](https://openrouter.ai/docs/guides/features/structured-outputs)).
   - Example output schema: `{"items":[{"id":str,"kind":"deadline|important|ignore","due":"ISO-8601|null","title":"≤8 words","course":str|null,"urgency":"now|today|briefing"}]}`.
   - *Drafting* uses the bigger Brain, and only when an Offer needs prose: a reply draft, or a study plan if #9 keeps that. Deadline Offers come from a template, so they need no Brain call.
2. **Batch messages into one call.** Send every candidate that has queued up in one request, each with a short id. The fixed instructions (about 500-700 tokens) are then paid once per batch, not once per message. Batching also keeps Karen inside Groq's request caps. Groq's rate-limit page shows **10 requests a minute, 100 a day, 8K tokens a minute and 200K tokens a day** for `gpt-oss-120b` and `-20b`. That page labels them base Developer-plan limits, and Groq says your account's [limits page](https://console.groq.com/settings/limits) has the actual values ([Groq rate limits](https://console.groq.com/docs/rate-limits)). Sending each of about 340 messages a day on its own would break 100 requests a day; about 12-16 batches would not.
3. **Stateless background calls.** The Messages API "is stateless, so you send the full conversation history with each request" ([Using the Messages API](https://platform.claude.com/docs/en/build-with-claude/working-with-messages)), and OpenAI-format APIs work the same way. A background triage call must therefore **not** reuse `build_convo()` or `brain.dart`'s `_history`, and must **not** send the `tools` array. `TOOLS` in `main.py` is about 12 KB of source, roughly 3,000 tokens, and the chat system prompt adds about 700 more. On Claude, tools also add a hidden tool-use system prompt of 496 tokens on Haiku 4.5 or 286 on Haiku 5.5 ([pricing: tool use](https://platform.claude.com/docs/en/about-claude/pricing#tool-use-pricing)). `_judge()` in `main.py` already follows this pattern: one user message, no tools, `max_completion_tokens` 400, `reasoning_effort: low`. The triage call should be built the same way.
4. **Cap the output and the reasoning.** Reasoning and "thinking" tokens are billed as output tokens ([Using the Messages API](https://platform.claude.com/docs/en/build-with-claude/working-with-messages)). Keep `reasoning_effort: "low"` on gpt-oss, use a low effort or no thinking on Claude, and set `max_tokens` to about 60 tokens per item.
5. **Prompt caching: it matters for chat, hardly at all for background batches.**

   | Provider | What gets cached | Minimum | Lifetime | Price |
   |---|---|---|---|---|
   | Anthropic (direct or through OpenRouter) | prefix of `tools`, `system`, `messages` up to the breakpoint; top-level `cache_control` places it automatically; up to 4 breakpoints | **4,096 tokens on Haiku 4.5**, **512 on Haiku 5.5** | 5 min (refreshed on each hit) or 1 h | write 1.25× (5 min) or 2× (1 h); read 0.1× |
   | Groq | automatic, `gpt-oss-20b`/`-120b` | 128-1,024 depending on model | expires "after 2 hours without use" | cached input 50% off, and it doesn't count toward rate limits |
   | OpenRouter routing | sticky routing to the same provider after a cached request (60 min) | per provider | | `cached_tokens` and `cache_discount` in the response |

   Sources: [Anthropic prompt caching](https://platform.claude.com/docs/en/build-with-claude/prompt-caching), [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing), [Groq prompt caching](https://console.groq.com/docs/prompt-caching), [OpenRouter prompt caching](https://openrouter.ai/docs/guides/best-practices/prompt-caching).

   What follows:
   - A lean triage prompt of about 600 tokens **can never be cached on Haiku 4.5**, because it is under the 4,096 minimum. "No error is returned"; it just isn't cached.
   - On Haiku 5.5 it could be, but batches 30-60 minutes apart outlive the 5-minute cache. A 1-hour write costs 2×, so it pays off only after two reads within the hour.
   - **For background work, batching saves more than caching.** Caching does pay off in the interactive chat path: Karen's tools plus system prompt (about 3,700 tokens and more) repeat within minutes there, which is what `main.py` and `brain.dart` already rely on.
   - Keep the fixed instructions first and the variable data last anyway. It costs nothing and lets Groq's automatic cache work.
6. **Batch APIs: not worth it here.** Anthropic's and Groq's batch APIs are 50% cheaper. Groq's batch window is 24 hours to 7 days ([Groq batch](https://console.groq.com/docs/batch), [Anthropic pricing: batch](https://platform.claude.com/docs/en/about-claude/pricing#batch-processing)). At about $0.004 a day the saving is fractions of a cent, and Offers would arrive late.

## Stage 4: Deadline, Offer and delivery

- **Merging Deadlines (#9).** Use the key `(course or sender, kind, due date ±1 day)`. Merge in code, not with the Brain. A new date for an existing key means the Deadline moved: update it and make an Offer only if the new date is earlier.
- **Offer text.** Fill a template from the triage JSON: what, when, source, and the proposed action (set reminders as Watchers at chosen points before the date). The Brain is called only for free-text work.
- **Urgency routing.** `urgency=now|today` within 7 AM-11 PM sends a Windows toast and an FCM `RemoteNotification`. Everything else goes into the Briefing, which is built once at 7 AM from the stored Deadlines and Offers. That is one Brain call of about 2k tokens in and 300 out for the spoken summary, or none if the Briefing is also templated.

## Cost estimate

**Assumptions** for one student day (rough; replace them with the per-stage counts after a week):

| Source | Incoming per day | Passing F0-F4 (to the Brain) |
|---|---|---|
| WhatsApp notifications (all chats) | 300 | allow-listed chats about 60, then the regex about 15 |
| Gmail | 40 | Primary/Updates about 15, allow-list + regex about 5 |
| College email | 10 | about 5 |
| Portal | 2-3 checks | about 2 changed rows |
| **Total** | **about 350** | **about 27 (about 8%)** |

**Token budget with the recommended design:**

| Call | Calls a day | Input tokens per call | Output tokens per call | Input a day | Output a day |
|---|---|---|---|---|---|
| Triage (batched, about 2-3 items each) | 12 | 600 instructions + 3×150 items ≈ 1,050 | 150 JSON + about 150 reasoning | 12.6k | 3.6k |
| Drafting (only prose Offers) | 2 | 1,500 | 200 | 3k | 0.4k |
| Briefing summary | 1 | 2,000 | 300 | 2k | 0.3k |
| **Total** | **15** | | | **about 18k** | **about 4.3k (say 5k)** |

**Money per day (list prices on 2026-12-15):**

| Brain | Input $/MTok | Output $/MTok | Per day | Per 30 days |
|---|---|---|---|---|
| Groq free plan, `gpt-oss-20b` triage + `gpt-oss-120b` drafting | 0 | 0 | **$0** (15 requests out of 100 a day, about 23k tokens out of 200K a day) | $0 |
| Claude Haiku 5.5 (`anthropic/claude-haiku-5.5` on OpenRouter) | 0.10 | 0.50 | 18k×0.10 + 5k×0.50 ≈ **$0.0043** | ≈ $0.13 |
| Groq paid, `gpt-oss-20b` | 0.17 | 0.36 | ≈ $0.0049 | ≈ $0.15 |
| Claude Haiku 4.5 (today's paid Brain) | 1.00 | 5.00 | 0.018 + 0.025 ≈ **$0.043** | ≈ $1.30 |

**Without the design:** each of the 350 messages sent alone through the chat path, at about 4,000 input tokens (tools + system prompt + message) and 200 output each, on Haiku 4.5:
- 1.4M input tokens × $1 = $1.40
- 70k output tokens × $5 = $0.35
- about **$1.75 a day, about $52 a month**
- prompt caching would bring this down, but not to cents, and Groq's free daily request cap would be blown by a factor of about 3.5

Price sources:
- [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing): Haiku 4.5 is $1/$5; Haiku 5.5 is $0.10/$0.50 for prompts up to 100k tokens.
- OpenRouter's public model list (`https://openrouter.ai/api/v1/models`, read 2026-12-15): `anthropic/claude-haiku-5.5` costs $0.10/$0.50, with a cache read at $0.01 and a cache write at $0.125. `anthropic/claude-haiku-4.5` costs $1/$5.
- Groq model pages: [gpt-oss-20b](https://console.groq.com/docs/model/openai/gpt-oss-20b) is $0.17 in, $0.09 cached in, $0.36 out; [gpt-oss-120b](https://console.groq.com/docs/model/openai/gpt-oss-120b) is $0.33, $0.17, $0.71.
- OpenRouter's free models (`:free`) allow 20 requests a minute. The daily limit is 50 requests on accounts that have bought fewer than 10 credits, and 1,000 on accounts that have bought at least 10 ([limits](https://openrouter.ai/docs/api/reference/limits)).

**Takeaway:** once the filters and batching are in place, the Brain costs almost nothing on any of these options. The real choice is privacy (#7): which provider may see message text.

## Which device does what

| Work | Phone | Laptop | Why |
|---|---|---|---|
| WhatsApp capture, F0-F3, queue | ✔ | | Only the phone sees WhatsApp. Event-driven, no polling. |
| Gmail, college mail, portal | | ✔ | Polling belongs on the plugged-in machine. Cursors let it catch up after sleep. |
| Regex F4, triage, Brain calls | (fallback) | ✔ | One place for API keys, dedupe across sources and the Deadline store. Each extra phone network request costs radio time. |
| Deadline store, Offers, Briefing | | ✔ | One source of truth, so the same Offer isn't made twice (a map open item). |
| Showing Offers | ✔ (FCM) | ✔ (toast) | FCM is Android's recommended path in Doze. |

**When the laptop is off or asleep:** the phone keeps its queue. If a queued item matches the urgent regex and the laptop hasn't answered for, say, 30 minutes, the phone may run **one batched triage call itself** and show a local notification. It uses the same lean prompt as the laptop; the phone already has Brain keys in `mobile/lib/config.dart`. Whether this fallback exists is a product choice for #7 and #10.

## Side findings (check before building)

- **Claude Haiku 5.5 costs a tenth of Haiku 4.5** ($0.10/$0.50 against $1/$5) and caches from 512 tokens instead of 4,096 ([Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing), [prompt caching](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)). Karen's paid Brain is still `anthropic/claude-haiku-4.5` (`main.py`, `OPENROUTER_MODEL`).
  - Before switching, test it. Anthropic's docs say `temperature`, `top_p` and `top_k` "are not supported on Claude 4.7 and later models" and return a 400 error on a non-default value. Karen sends `temperature: 0.5` (`main.py` `groq_stream`, `brain.dart` `_stream`).
  - It's not confirmed whether OpenRouter strips the parameter or passes the error through.
- **`qwen/qwen3.8-27b:free`**, Karen's default OpenRouter free model (`main.py`, `OPENROUTER_FREE_MODEL`), was **not in OpenRouter's public model list** on 2026-12-15. `google/gemma-4-26b-a4b-it:free`, the free fallback, was there.
- **Free models and privacy (#7):** OpenRouter has "separate settings for paid and free models" for allowing providers that may train on prompts. It can enforce Zero Data Retention per request with `provider.zdr: true` ([OpenRouter logging](https://openrouter.ai/docs/guides/privacy/logging)).

## Open questions, by ticket

- **#7 Which messages, which Brain:** the allow-list is the biggest lever on both tokens and privacy. Decide:
  - whether allow-listed *people* skip the regex
  - whether background triage may use free models (and with ZDR or no-training routing on)
  - whether triage runs on Haiku 5.5
- **#8 College email and portal:** the answer chooses between Graph delta, IMAP and page reading. It also shows whether the portal sends `ETag`/`Last-Modified` and has a structured date column (parser, no Brain).
- **#9 What happens with a Deadline:** confirm that Deadline Offers are templates, not Brain-written. Confirm the merge key `(course/sender, kind, due ±1 day)` and the "moved earlier means a new Offer" rule.
- **#10 Offer look and answer:** this design assumes FCM `RemoteNotification` for urgent Offers and `BackgroundSync` to clear the other device. That needs a Firebase project, a service account on the laptop, and the FCM plugin in the app. Also: the "never for this kind" button doubles as the false-alarm signal for tuning F2/F4.
- **#11 Tray:** the laptop is the hub, so Karen should start with Windows, as already settled. Decide what the tray shows when the phone's queue is waiting because the laptop was asleep.
- **#12 Gmail:** start with `history.list` every 10 minutes while awake, plus a catch-up on wake. Add `watch` + Pub/Sub (pull) only if that latency is too slow. That needs a billing account check.
- **#13 WhatsApp in the background:** capture natively in the listener service and keep the queue in SQLite, not a 60-item Dart list. Measure battery against the cached-engine approach. Use the MessagingStyle findings to define the F3 dedupe hash.
- **#14 Reading college mail and portal:** prefer delta or cursor APIs, select `bodyPreview` instead of full bodies, and check the portal at most 2-3 times a day.

## How to verify these numbers

- **Tokens and cost:** OpenRouter responses already include `usage` (Karen sets `usage.include`), with `cached_tokens` and `cache_discount`. Groq returns `usage.prompt_tokens_details.cached_tokens`. Log them for the triage call separately from chat.
- **Pass rates:** keep per-stage counters (F0-F4, triage `kind`) for 7 days, with no message text in the log.
- **Phone battery:** run `adb shell dumpsys batterystats` before and after a day, with `deviceidle force-idle` tests for Doze ([Doze testing](https://developer.android.com/training/monitoring-device-state/doze-standby#testing_doze)), and `adb shell am get-standby-bucket com.koushik.anvi` for the bucket ([App Standby](https://developer.android.com/topic/performance/appstandby)).
