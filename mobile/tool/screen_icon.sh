#!/usr/bin/env bash
# Checks Karen's icon over other apps on a real Android (spec #38), with the real icon, screen reader and mic and a
# scripted Brain (integration_test/screen_icon_app.dart): "stay on screen", the icon over Chrome, tap and ask, the
# real page text cleaned and sent only to the private call, a quiet finish and "Response is ready", a bank's
# website refused, the mic opening on a tap after Karen has been in the background (with the phone forced into
# deep sleep), dragging, and removing the icon on the X. Build first:
#   flutter build apk --debug --target-platform android-x64 -t integration_test/screen_icon_app.dart
# It installs a debug app and turns on its accessibility service: use an emulator, not a phone with Karen on it.
#   WAIT=3600 bash tool/screen_icon.sh    # seconds in the background before the mic check (default 60)
set -u
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi; PORT=8765
cd "$(dirname "$0")/.."
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@"; }
fails=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
logs() { a logcat -d | grep -oE "\[screen-loop\].*"; }
seen() { logs | grep -qF -- "$1"; }
wait_for() { for _ in $(seq "${2:-30}"); do seen "$1" && return 0; sleep 1; done; return 1; }
tap_text() { # taps a button by its text, if it is on screen (Chrome's first-run prompts, an emulator's ANR dialog)
  a shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  local b; b=$(a shell cat /sdcard/ui.xml | grep -oE "text=\"$1\"[^>]*bounds=\"\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]" | grep -oE "[0-9]+" | tail -4 | tr '\n' ' ')
  [ -n "$b" ] && set -- $b && a shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2)); }
frame() { # left top right bottom of the icon's window, or nothing when it isn't on screen
  a shell dumpsys window windows | sed -n "/u0 $APP}:/,/Window #/p" | grep -m1 -oE " frame=\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]" | grep -oE "[0-9]+" | tr '\n' ' '; }
icon_xy() { set -- $(frame); local r=$((($4 - $2) / 2)); echo "$(($1 + r)) $(($4 - r))"; } # while the window is just the icon
dark_at() { # the icon's dark middle is at this point of the screen (Chrome's page is white)
  a exec-out screencap | python -I -c "import sys; d = sys.stdin.buffer.read(); w = int.from_bytes(d[:4], 'little')
o = 16 + (int(sys.argv[2]) * w + int(sys.argv[1])) * 4; sys.exit(0 if sum(d[o:o + 3]) < 200 else 1)" "$1" "$2"; }
tap_icon() { a logcat -c; set -- $(icon_xy); a shell input tap "$1" "$2"; }
listening_mic() { # Android records the mic for Karen, and isn't giving her silence instead (as it does in the background)
  for _ in 1 2 3 4 5; do a shell dumpsys audio | grep "pack:$APP" | grep -q "silenced:false" && return 0; sleep 1; done; return 1; }
allow_reading() { # Android drops a cleared or reinstalled app from Accessibility a moment later, so wait until it is bound
  for _ in $(seq 10); do
    a shell settings put secure enabled_accessibility_services $APP/com.koushik.anvi.screen.ScreenReaderService
    a shell settings put secure accessibility_enabled 1
    sleep 3; a shell dumpsys accessibility | grep -A1 "Bound services" | grep -q "$APP" && return 0
  done; return 1; }

PAGES=$(mktemp -d)
{ echo '<!doctype html><meta name=viewport content="width=device-width"><title>Notes</title><h1>Normalisation</h1>'
  echo '<p>Third normal form removes transitive dependencies.</p><p>482913 is your OTP for login</p>'
  echo '<p>Password <input type=password value=hunter2></p><p>Second normal form removes partial dependencies.</p>'; } > "$PAGES/notes.html"
{ echo '<!doctype html><meta name=viewport content="width=device-width"><title>Offers</title>'
  for i in $(seq 40); do echo "<p>Offer $i on the savings account</p>"; done; } > "$PAGES/offers.html"
python -I -m http.server $PORT --bind 127.0.0.1 --directory "$PAGES" >/dev/null 2>&1 & SERVER=$!
trap 'kill $SERVER; rm -rf "$PAGES"; a shell dumpsys deviceidle unforce >/dev/null' EXIT

a install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null || exit 1
a shell pm clear $APP >/dev/null
for p in RECORD_AUDIO POST_NOTIFICATIONS; do a shell pm grant $APP android.permission.$p; done
a shell appops set $APP SYSTEM_ALERT_WINDOW allow
allow_reading || echo "couldn't turn on the screen reader"
a shell 'echo "chrome --disable-fre --no-default-browser-check --no-first-run" > /data/local/tmp/chrome-command-line'
a shell am set-debug-app --persistent com.android.chrome
a reverse tcp:$PORT tcp:$PORT >/dev/null
tap_text Wait # the emulator's "System UI isn't responding" hides the icon while it is up

echo "== stay on screen"
a logcat -c; a shell am start -W -n $APP/.MainActivity >/dev/null
wait_for "stay on screen:" 60; logs | grep -E "access:|stay on screen:"
check "the icon is turned on" 'seen "stay on screen: {done:"'
a shell am start -W -a android.intent.action.VIEW -d "http://127.0.0.1:$PORT/notes.html" com.android.chrome >/dev/null
sleep 6; tap_text "No thanks"; sleep 2
check "the icon shows over Chrome" '[ -n "$(frame)" ] && seen "icon shown: true"'
echo "   icon window: $(frame)"

echo "== tap and ask about the page"
tap_icon; wait_for "mic opened" 15
check "the mic opens after a tap, and Android isn't silencing it" listening_mic
wait_for "said: Answer" 40; logs
check "the page text, cleaned, went to the private call" 'seen "private call to api.groq.com" && seen "Third normal form removes transitive dependencies." && seen "Second normal form"'
check "no code or password reached Dart" '! logs | grep -qE "482913|hunter2"'
check "the answer was spoken" 'seen "said: Answer 1"'

echo "== tap while she thinks: she finishes quietly"
set -- $(icon_xy); x=$1; y=$2
tap_icon; wait_for "brain thinking slowly" 30; set -- $(icon_xy); a shell input tap "$1" "$2"
wait_for "Response is ready" 30; sleep 1; logs | grep -E "event|ready"
check "nothing was said, and \"Response is ready\" shows" 'seen "Response is ready" && ! seen "said:"'
set -- $(frame); echo "   icon window: $*"
check "the icon stayed where it was" 'dark_at $x $((y + 40))'
a logcat -c; a shell input tap $(($1 + 60)) $(($2 + 40)) # the message is above the icon
wait_for "said: Answer 2" 15; logs
check "tapping the message says the answer" 'seen "icon event: readyTapped" && seen "said: Answer 2"'

echo "== a bank's website"
a shell am start -W -a android.intent.action.VIEW -d "http://netbanking.hdfcbank.localhost:$PORT/offers.html" com.android.chrome >/dev/null
sleep 6; tap_icon; wait_for "brain was told" 40; logs | grep -E "read:|told"
check "the page is refused as private, and none of it is sent" 'seen "read: problem private" && ! seen "Offer 1 on"'

echo "== the mic after ${WAIT:-60} s in the background, in deep sleep"
a shell input keyevent KEYCODE_HOME
a shell dumpsys deviceidle force-idle >/dev/null; a shell am set-standby-bucket $APP rare
sleep "${WAIT:-60}"
tap_icon; wait_for "mic opened" 15
check "the mic opens on a tap, and Android isn't silencing it" 'seen "mic opened: true" && listening_mic'
wait_for "icon state: waiting" 15; logs
check "it closes by itself when nothing is said" 'seen "mic closed" && ! seen "heard"'
a shell dumpsys deviceidle unforce >/dev/null

echo "== drag, then drop on the X"
a logcat -c; set -- $(icon_xy); a shell input swipe "$1" "$2" 700 900 800; sleep 2
moved=$(frame); echo "   icon window: $moved"
check "the icon moves with the finger, and a drag isn't a tap" '[ "${moved%% *}" -gt 500 ] && ! seen "tapped"'
set -- $(icon_xy); W=$(a shell wm size | grep -oE "[0-9]+x[0-9]+" | tail -1)
a shell input swipe "$1" "$2" $((${W%x*} / 2)) $((${W#*x} * 88 / 100)) 1200; sleep 3; logs
check "dropped on the X, it is removed" 'seen "icon event: removed" && [ -z "$(frame)" ]'
check "and Karen's service stops" '! a shell dumpsys activity services $APP | grep -q flutter_foreground_task'
check "and it stays off" 'a shell "run-as $APP cat app_flutter/karen_state.json" | grep -q "\"screen_icon\":false"'

echo "== the screen reader's own process: $(a shell dumpsys meminfo $APP:screen | grep -oE 'TOTAL PSS: +[0-9]+') kB"
echo "$fails failed"
