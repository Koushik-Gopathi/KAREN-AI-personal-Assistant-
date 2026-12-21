#!/usr/bin/env bash
# Checks Karen as the Phone's assistant on a real Android (spec #40), with the real long-press path, screen text,
# icon, service and mic, and a scripted Brain (integration_test/assist_app.dart): installing her changes nothing,
# she is listed in Android's settings and picked there, a long-press (KEYCODE_ASSIST) makes her listen when her
# app isn't running and when it is (timed), the screen's text comes from Android without the screen reader, a
# bank's website is refused, nothing is read from the lock screen, and going back to the old assistant. Build first:
#   flutter build apk --debug --target-platform android-x64 -t integration_test/assist_app.dart
# It installs a debug app and changes the phone's assistant: use an emulator, not a phone with Karen on it.
#   RUNS=3 bash tool/assistant_gesture.sh    # how many times to time a start with her app not running
set -u
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi; PORT=8766
ROLE=android.app.role.ASSISTANT
cd "$(dirname "$0")/.."
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@"; }
fails=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
logs() { a logcat -d | grep -oE "\[screen-loop\].*"; }
seen() { logs | grep -qF -- "$1"; }
wait_for() { for _ in $(seq "${2:-30}"); do seen "$1" && return 0; sleep 1; done; return 1; }
ui() { a shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; a shell cat /sdcard/ui.xml; }
on_screen() { ui | grep -qF "text=\"$1\""; }
tap_text() { # taps the first thing on screen with this text
  local b; b=$(ui | grep -oE "text=\"$1\"[^>]*bounds=\"\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]" | head -1 | grep -oE "[0-9]+" | tail -4 | tr '\n' ' ')
  [ -n "$b" ] && set -- $b && a shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2)); }
holder() { a shell cmd role get-role-holders $ROLE | tr -d '\r'; }
frame() { # Karen's icon window, or nothing when it isn't on screen
  a shell dumpsys window windows | sed -n "/u0 $APP}:/,/Window #/p" | grep -m1 -oE " frame=\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]" | grep -oE "[0-9]+" | tr '\n' ' '; }
service_on() { a shell dumpsys activity services $APP | grep -q flutter_foreground_task; }
listening_mic() { # Android records the mic for Karen, and isn't giving her silence instead
  for _ in 1 2 3; do a shell dumpsys audio | grep "pack:$APP" | grep -q "silenced:false" && return 0; sleep 0.5; done; return 1; }
press() { a logcat -c; a shell "log -t KarenCheck sent; cmd input keyevent KEYCODE_ASSIST"; }
timing() { # from the key to Karen's session, to her Dart code, to the mic opening (ms)
  a logcat -d -v epoch | awk '
    /KarenCheck: sent/ && !k {k=$1} /Start proc .*com.koushik.anvi\/.*AssistSessionService/ && !p {p=$1}
    /KarenAssist: pressed/ && !s {s=$1} /dart main started/ && !d {d=$1} /mic opened: / && !m {m=$1}
    END { printf "   key->session %d ms", (s-k)*1000; if (p) printf ", (process started at +%d ms)", (p-k)*1000;
          if (d) printf ", ->dart main +%d ms", (d-k)*1000; printf ", ->mic open %d ms\n", (m-k)*1000 }'; }

PAGES=$(mktemp -d)
{ echo '<!doctype html><meta name=viewport content="width=device-width"><title>Notes</title><h1>Normalisation</h1>'
  echo '<p>Third normal form removes transitive dependencies.</p><p>482913 is your OTP for login</p>'
  echo '<p>Password <input type=password value=hunter2></p><p>Second normal form removes partial dependencies.</p>'; } > "$PAGES/notes.html"
{ echo '<!doctype html><meta name=viewport content="width=device-width"><title>Offers</title>'
  for i in $(seq 40); do echo "<p>Offer $i on the savings account</p>"; done; } > "$PAGES/offers.html"
python -I -m http.server $PORT --bind 127.0.0.1 --directory "$PAGES" >/dev/null 2>&1 & SERVER=$!
trap 'kill $SERVER; rm -rf "$PAGES"' EXIT

BEFORE=$(holder); echo "== the phone's assistant before: ${BEFORE:-none}"
a install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null || exit 1
a shell pm clear $APP >/dev/null
for p in RECORD_AUDIO POST_NOTIFICATIONS; do a shell pm grant $APP android.permission.$p; done
a shell appops set $APP SYSTEM_ALERT_WINDOW allow
a shell settings put secure enabled_accessibility_services "''" # the screen reader is off: text comes from Android
a shell settings put secure assist_structure_enabled 1
a shell 'echo "chrome --disable-fre --no-default-browser-check --no-first-run" > /data/local/tmp/chrome-command-line'
a shell am set-debug-app --persistent com.android.chrome
a reverse tcp:$PORT tcp:$PORT >/dev/null
check "installing Karen changes nothing" '[ "$(holder)" = "$BEFORE" ] && [ -z "$(a shell pidof $APP:assistant)" ]'

echo "== listed in Android's settings, and picked there"
a shell am start -a android.settings.VOICE_INPUT_SETTINGS >/dev/null; sleep 4
echo "   the page that opens: $(ui | grep -oE 'text="[^"]+"' | head -8 | tr '\n' ' ')"
on_screen Karen || { tap_text "Default digital assistant app" || tap_text "Digital assistant app"; sleep 3; }
echo "   choices: $(ui | grep -oE 'text="[^"]+"' | tr '\n' ' ' | cut -c1-300)"
check "Karen is in the list" 'on_screen Karen'
tap_text Karen; sleep 3
echo "   then: $(ui | grep -oE 'text="[^"]+"' | tr '\n' ' ' | cut -c1-300)"
tap_text OK || tap_text "Agree"; sleep 3
check "picking her makes her the Phone's assistant" '[ "$(holder)" = "$APP" ]'
[ "$(holder)" = "$APP" ] || a shell cmd role add-role-holder $ROLE $APP 0
sleep 5
echo "   voice_interaction_service: $(a shell settings get secure voice_interaction_service | tr -d '\r')"
check "Android keeps only her tiny process running" '[ -n "$(a shell pidof $APP:assistant)" ] && [ -z "$(a shell pidof $APP)" ]'
echo "   the :assistant process: $(a shell dumpsys meminfo $APP:assistant | grep -oE 'TOTAL PSS: +[0-9]+') kB"
a shell input keyevent KEYCODE_HOME; sleep 2

for run in $(seq "${RUNS:-3}"); do
  echo "== long-press with her app not running ($run)"
  pid=$(a shell pidof $APP | tr -d '\r'); [ -n "$pid" ] && a shell run-as $APP kill -9 "$pid"; sleep 2
  press; wait_for "mic opened" 30; timing
  [ "$run" = 1 ] && {
    check "she listens, and Android isn't silencing the mic" 'seen "mic opened: true" && listening_mic'
    check "her service runs for it, with no window of hers" 'service_on && ! a shell dumpsys activity activities | grep -q "topResumedActivity.*$APP"'
    check "her icon shows while she listens" '[ -n "$(frame)" ]'
  }
  wait_for "press ended" 30; logs | grep -E "phone assistant|app |read:|said:|press ended" | head -8
  [ "$run" = 1 ] && {
    check "she answers aloud, then everything goes" 'seen "said: Answer" && sleep 2 && ! service_on && [ -z "$(frame)" ]'
    check "she knows she is the Phone's assistant" 'seen "phone assistant: {assistant: you"'
  }
done

echo "== long-press with her app running"
press; wait_for "mic opened" 15; timing; wait_for "press ended" 30

echo "== the screen's text comes from Android, without the screen reader"
a shell am start -W -a android.intent.action.VIEW -d "http://127.0.0.1:$PORT/notes.html" com.android.chrome >/dev/null
sleep 6; tap_text "No thanks"; sleep 2
press; wait_for "press ended" 40; logs | grep -E "read:|private call|said:"
check "the page's text, cleaned, went to the private call" 'seen "private call to api.groq.com" && seen "Third normal form removes transitive dependencies." && seen "Second normal form"'
check "no code or password reached Dart" '! logs | grep -qE "482913|hunter2"'
check "the screen reader stayed off" '! a shell settings get secure enabled_accessibility_services | grep -q $APP'

echo "== a bank's website"
a shell am start -W -a android.intent.action.VIEW -d "http://netbanking.hdfcbank.localhost:$PORT/offers.html" com.android.chrome >/dev/null
sleep 6; press; wait_for "press ended" 40; logs | grep -E "read:|told"
check "the page is refused as private, and none of it is sent" 'seen "read: problem private" && ! seen "Offer 1 on"'

echo "== the lock screen"
LOCK_WAS=$(a shell locksettings get-disabled | tr -d '\r') # an emulator often has no lock screen: give it the swipe one
a shell locksettings set-disabled false
a shell input keyevent KEYCODE_SLEEP; sleep 2; a shell input keyevent KEYCODE_WAKEUP; sleep 2
echo "   locked: $(a shell dumpsys window | grep -oE 'mDreamingLockscreen=[a-z]+|isKeyguardShowing=[a-z]+|mKeyguardShowing=[a-z]+' | head -2 | tr '\n' ' ')"
press; wait_for "press ended" 40; logs | grep -E "read:|told|said:|mic opened"
check "she listens and answers, but doesn't read the screen" 'seen "mic opened: true" && seen "read: problem locked" && seen "said:"'
a shell wm dismiss-keyguard; sleep 2; a shell locksettings set-disabled "$LOCK_WAS"

echo "== back to the old assistant"
a shell am start -a android.settings.VOICE_INPUT_SETTINGS >/dev/null; sleep 4
on_screen None || { tap_text "Digital assistant app"; sleep 3; }
tap_text "${OLD_LABEL:-None}"; sleep 3; tap_text OK; sleep 3 # OLD_LABEL: the old assistant's name, if there was one
[ -z "$BEFORE" ] || [ "$(holder)" = "$BEFORE" ] || a shell cmd role add-role-holder $ROLE "$BEFORE" 0
check "the old assistant is back" '[ "$(holder)" = "$BEFORE" ]'
sleep 3; press; sleep 8
check "a long-press doesn't reach Karen any more" '! a logcat -d | grep -q "KarenAssist: pressed"'
echo "$fails failed"
