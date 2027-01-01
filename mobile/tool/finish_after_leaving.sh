#!/usr/bin/env bash
# Checks on a real Android that Karen finishes her work after the user leaves her app (issue #55): the whole app, with
# scripted services on this computer (integration_test/finish_after_leaving_app.dart, tool/scripted_services.py). A
# question that takes over a minute is left with the home button, with the screen turned off, by swiping her away, and
# with her icon on; it is also stopped in the middle. Needs an emulator, which reaches the computer as 10.0.2.2. Build first:
#   flutter build apk --debug --target-platform android-x64 -t integration_test/finish_after_leaving_app.dart
#   bash tool/finish_after_leaving.sh             # everything, about 12 minutes
#   ONLY="home swipe" bash tool/finish_after_leaving.sh   # some of: home off swipe killed icon without
#   SECONDS_EACH=25 ...                           # how long the Brain takes for each of its 4 answers (default 20)
set -u
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi; PORT=8766
cd "$(dirname "$0")/.."
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@"; }
fails=0
check() { if eval "$2"; then echo "  PASS $1"; else echo "  FAIL $1"; fails=$((fails + 1)); fi; }
wanted() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }

LOG=$(mktemp); EACH="${SECONDS_EACH:-20}"
python -I tool/scripted_services.py $PORT "$EACH" "$(cygpath -m "$LOG" 2>/dev/null || echo "$LOG")" & SERVER=$!
trap 'kill $SERVER; a shell su 0 pm enable $APP/$APP.StayOnService >/dev/null' EXIT
said() { grep -qF -- "$1" "$LOG"; }
wait_for() { for _ in $(seq "$2"); do said "$1" && return 0; sleep 1; done; return 1; }

state() { a shell "run-as $APP cat app_flutter/karen_state.json"; }
facts() { state | grep -oE '"fact":"step [0-9]' | wc -l; }
service() { # her own service, when it runs in the foreground
  a shell dumpsys activity services $APP | awk '/ServiceRecord/ { mine = /StayOnService/ } mine' | grep "isForeground=true"; }
listening_service() { a shell dumpsys activity services $APP | grep -q "flutter_foreground_task"; }
played() { # her last sound: she asked for the speaker, and for how many seconds sound came out of it
  a shell dumpsys audio | python -I -c "
import re, sys
log, pid = sys.stdin.read(), sys.argv[1]
ms = lambda t: sum(int(x) * f for x, f in zip(t.split(':'), (3600000, 60000, 1000, 1)))
ids = re.findall(r'new player piid:(\d+) uid/pid:\d+/' + pid + r' .*MediaPlayer', log)
if not ids or not re.search(r'requestAudioFocus\(\) from uid/pid \d+/' + pid, log): sys.exit()
at = lambda what: re.findall(r' (\S+) player piid:' + ids[-1] + ' ' + what, log)
on, off = at('format update'), at('event:stopped')
if on and off: print('sound for %.1f s' % ((ms(off[0]) - ms(on[0])) / 1000))" "$1"; }
recording() { a shell cmd appops get $APP RECORD_AUDIO | grep -q "running"; } # Android's own record of who has the mic open
holds_awake() { a shell dumpsys power | sed -n '/^Wake Locks: size/,/^ *\r*$/p' | grep -q "karen:finishing"; } # not its history, further down
awake() { a shell dumpsys power | grep -q "mWakefulness=Awake"; }
in_front() { a shell dumpsys activity activities | grep -m1 -E "topResumedActivity|ResumedActivity" | grep -q "$APP"; }
task() { a shell dumpsys activity recents | sed 's/\r//' | grep -oE "Task\{[^}]*$APP[^}]*" | grep -oE " #[0-9]+" | head -1 | tr -d ' #'; }

fresh() { # Karen from nothing, with the settings in $1, open and with a question on its way
  a shell am force-stop $APP; a shell pm clear $APP >/dev/null
  for p in RECORD_AUDIO POST_NOTIFICATIONS; do a shell pm grant $APP android.permission.$p; done
  a shell appops set $APP SYSTEM_ALERT_WINDOW "${2:-default}"
  a shell "run-as $APP mkdir -p app_flutter"
  printf '{"settings":{"version":2,"sounds":false%s}}' "$1" | a shell "run-as $APP sh -c 'cat > app_flutter/karen_state.json'"
  a shell input keyevent KEYCODE_WAKEUP; a shell wm dismiss-keyguard
  a logcat -c; ask; }
ask() { # through "Share to Karen", which asks at once
  : > "$LOG"
  a shell "am start -W -n $APP/.MainActivity -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT 'three things to remember'" >/dev/null
  wait_for "brain asked, 0" 180 || echo "  (the question didn't arrive)"; START=$(date +%s); }
finishes() { # waits for the answer while Karen must not be on screen
  local front=0 pid; pid=$(a shell pidof $APP | tr -d '\r')
  for _ in $(seq $((EACH * 4 + 60))); do awake && in_front && front=1; said "voice: All 3 steps are done." && break; sleep 1; done
  echo "  $(($(date +%s) - START)) s after the question"; cat "$LOG" | sed 's/^/    /'
  check "all three steps were done, and the answer came" 'said "voice: All 3 steps are done." && [ "$(facts)" = 3 ]'
  check "it took over a minute" '[ $(($(date +%s) - START)) -gt 60 ]'
  check "Karen was never on screen meanwhile" "[ $front = 0 ]"
  sleep 8; local sound; sound=$(played "$pid"); echo "    $sound"
  check "the answer was heard to its end (a clip of 5 s)" '[[ "$sound" =~ for\ (4\.[5-9]|[5-9]|1[0-4]) ]]'
  check "the mic is closed" '! recording'; }
lets_go() {
  for _ in $(seq 30); do [ -z "$(service)" ] && break; sleep 1; done; sleep 2
  check "her service has stopped, and holds no wake lock" '[ -z "$(service)" ] && ! holds_awake'
  check "nothing is left as unfinished" '! state | grep -q unfinished'; }

a install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null || exit 1

if wanted home; then
  echo "== left with the home button"
  fresh ""; a shell input keyevent KEYCODE_HOME; sleep 8
  check "her service runs, without the microphone" 'service | grep -q "types=0x00000003"'; service | sed 's/^/    /'
  finishes; lets_go
fi
if wanted off; then
  echo "== the screen turned off, and the phone in deep sleep"
  fresh ""; a shell input keyevent KEYCODE_SLEEP; sleep 3
  a shell dumpsys battery unplug; a shell dumpsys deviceidle force-idle
  finishes; lets_go
  a shell dumpsys deviceidle unforce >/dev/null; a shell dumpsys battery reset; a shell input keyevent KEYCODE_WAKEUP
fi
if wanted swipe; then
  echo "== swiped away in the middle"
  fresh ""; a shell input keyevent KEYCODE_APP_SWITCH; sleep 5
  a shell input swipe 540 1100 540 100 200; sleep 4
  [ -n "$(task)" ] && { echo "  (the swipe missed; her task is removed as a swipe does)"; a shell am stack remove "$(task)"; sleep 2; }
  check "her window is gone from Recents" '[ -z "$(task)" ]'
  finishes; lets_go
  check "her engine is closed too" 'a logcat -d | grep -q "KarenStayOn: engine closed"'
  ask; wait_for "brain answered" $((EACH + 30))
  check "opened again, she answers" 'said "brain answered"'
fi
if wanted killed; then
  echo "== stopped by Android in the middle"
  fresh ""; left=$(date +%s); a shell input keyevent KEYCODE_HOME
  for _ in $(seq 60); do state | grep -q '"unfinished"' && break; sleep 0.5; done
  check "she noted what she was working on ($(($(date +%s) - left)) s after leaving; the emulator can be far slower than a phone)" 'state | grep -q "\"unfinished\""'
  a shell am force-stop $APP; : > "$LOG"
  a shell am start -W -n $APP/.MainActivity >/dev/null; wait_for "I was stopped" 180
  for _ in $(seq 120); do state | grep -q '"unfinished"' || break; sleep 1; done; sed 's/^/    /' "$LOG"
  check "opened again, she says what was stopped" 'said "voice: I was stopped before I finished"'
  check "and forgets it once she has said it" 'state | grep -q "\"settings\"" && ! state | grep -q "\"unfinished\""'
  a shell am force-stop $APP; : > "$LOG"; a shell am start -W -n $APP/.MainActivity >/dev/null
  for _ in $(seq 180); do recording && break; sleep 1; done # she listens after the moment to say it, however slow she starts
  check "and only once: opened once more, she just listens" 'recording && ! said "I was stopped"'
fi
if wanted icon; then
  echo "== with her icon on"
  fresh ',"screen_icon":true' allow; a shell input keyevent KEYCODE_HOME; sleep 6
  check "her icon's service keeps her running, and no second one starts" 'listening_service && [ -z "$(service)" ]'
  wait_for "brain asked, 3" $((EACH * 4 + 60)); sleep $((EACH + 8)); sed 's/^/    /' "$LOG"
  a shell uiautomator dump --windows /sdcard/ui.xml >/dev/null 2>&1
  check "the answer waits above her icon, and nothing was said" '! said "voice:" && a shell cat /sdcard/ui.xml | grep -q "Response is ready"'
  check "all three steps were done" '[ "$(facts)" = 3 ]'
fi
if wanted without; then
  echo "== to compare, the same question with her service switched off (what happened up to 1.2.3)"
  a shell su 0 pm disable $APP/$APP.StayOnService | sed 's/^/    /'
  fresh ""; a shell input keyevent KEYCODE_HOME
  wait_for "voice: All 3" $((EACH * 4 + 60)); sed 's/^/    /' "$LOG"
  a logcat -d | grep -E "freez.*$APP|KarenStayOn" | tail -5
  a shell su 0 pm enable $APP/$APP.StayOnService >/dev/null
  said "voice: All 3" && echo "  (she finished anyway on this Android)" || echo "  (she didn't finish)"
fi
echo "$fails failed"
