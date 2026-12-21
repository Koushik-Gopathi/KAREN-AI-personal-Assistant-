#!/usr/bin/env bash
# Takes Karen's memory, process state and battery readings over USB (or on an emulator), the same way every
# time, so a build can be compared with the one before it. Steps from
# docs/research/phone-memory-and-battery-alternatives.md ("How to measure on your own phone").
#
#   tool/measure.sh state <name> [wait seconds]   sets up one state, waits (default 300), prints one line
#   tool/measure.sh runs <name> [n] [wait]        the same n times (default 3), then the middle values
#   tool/measure.sh now                           readings as things are, without changing anything
#   tool/measure.sh start                         how long a cold start takes (ms), three times
#   tool/measure.sh battery-reset                 on the phone, unplugged afterwards for a normal day
#   tool/measure.sh battery                       Karen's share after that day
#
# States (the spec's, plus S5):
#   screen      Karen on screen, asleep
#   recents     background listening on, Karen in Recents, screen off
#   swiped      background listening on, swiped away, screen off
#   off         background listening and the icon off, notification access on, swiped away, screen off
#   noaccess    as "off", with notification access off too
# The icon has no switch on screen (it is turned on by voice), so "icon on" is read with `now` after asking.
# Turn background listening on or off in Karen's settings first: the states only open and close the app.
#
# Use the release build (debug builds don't show real memory use). The Karen on the phone is used as it is:
# install the build to measure before running this. Columns: process, TOTAL PSS and Private Dirty in KB,
# oom_score_adj (900 or more: cached, Android may take the memory back), the process's state in the LRU list.
set -u
ADB="${ADB:-$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe}"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@" | tr -d '\r'; }

# The phone's own voice: Google's on most phones, else whatever engine is set.
tts_engine() {
  local e; e=$(a shell settings get secure tts_default_synth)
  [ -z "$e" ] || [ "$e" = null ] && e=com.google.android.tts
  echo "$e"
}

# "pss privateDirty" of one process, from the TOTAL row of dumpsys meminfo
mem() {
  a shell dumpsys meminfo "$1" | awk '$1 == "TOTAL" && $2 ~ /^[0-9]+$/ { print $2, $3; exit }'
}

# one line per process of Karen's (main, :messages, :screen) and the voice engine: name pss dirty adj lru-state
readings() {
  local tts procs p pid m adj lru
  tts=$(tts_engine)
  procs="$APP $APP:messages $APP:screen $tts"
  for p in $procs; do
    pid=$(a shell pidof "$p" | awk '{print $1}')
    if [ -z "$pid" ]; then
      echo "$p - - - gone"
      continue
    fi
    m=$(mem "$pid"); [ -z "$m" ] && m="- -"
    adj=$(a shell cat "/proc/$pid/oom_score_adj" 2>/dev/null); [ -z "$adj" ] && adj=-
    # e.g. "  #12: cch+ 5  CEM  ---- 4321:com.koushik.anvi/u0a190" -> cch+5
    lru=$(a shell dumpsys activity lru | awk -v p="$pid:$p/" 'index($0, p) { print $2 $3; exit }')
    echo "$p $m $adj ${lru:--}"
  done
}

screen_off() { a shell input keyevent KEYCODE_SLEEP; }
screen_on() { a shell input keyevent KEYCODE_WAKEUP; a shell wm dismiss-keyguard >/dev/null 2>&1; }

open_karen() {
  screen_on
  a shell am start -W -n $APP/.MainActivity >/dev/null
  sleep 8 # her first frame, the mic and the listener
}

# Like swiping Karen away in Recents: her task is removed, the process stays for Android to deal with.
swipe_away() {
  local task
  task=$(a shell am stack list 2>/dev/null | awk -v p="$APP/" 'index($0, p) && match($0, /taskId=[0-9]+/) {
    print substr($0, RSTART + 7, RLENGTH - 7); exit }')
  [ -z "$task" ] && task=$(a shell dumpsys activity recents | awk -v p="A=[0-9]+:$APP" '$0 ~ p && match($0, /#[0-9]+/) {
    print substr($0, RSTART + 1, RLENGTH - 1); exit }')
  if [ -n "$task" ]; then a shell am stack remove "$task" >/dev/null 2>&1 || a shell cmd activity remove-task "$task" >/dev/null 2>&1
  fi
}

go_home() { a shell input keyevent KEYCODE_HOME; }

access() { # on | off
  local c=$APP/$APP.messages.KarenNotificationListener
  if [ "$1" = on ]; then a shell cmd notification allow_listener "$c"; else a shell cmd notification disallow_listener "$c"; fi
}

set_state() {
  a shell am force-stop $APP # each run starts from a fresh process
  case "$1" in
    screen) access on; open_karen ;;
    recents) access on; open_karen; go_home; screen_off ;;
    swiped|off) access on; open_karen; go_home; swipe_away; screen_off ;;
    noaccess) access off; open_karen; go_home; swipe_away; screen_off ;;
    *) echo "unknown state $1" >&2; exit 1 ;;
  esac
}

state() { # name wait
  set_state "$1"
  sleep "${2:-300}"
  readings | sed "s/^/$1 /"
  screen_on
}

# middle value of each column per process, over the runs printed by `state`
middle() {
  awk '{ key = $1 " " $2; k[key] = 1; n[key]++; pss[key, n[key]] = $3; dirty[key, n[key]] = $4; adj[key, n[key]] = $5; lru[key, n[key]] = $6 }
    function mid(arr, key, c,   i, j, t, v) {
      for (i = 1; i <= c; i++) v[i] = arr[key, i]
      for (i = 1; i <= c; i++) for (j = i + 1; j <= c; j++) if (v[j] + 0 < v[i] + 0) { t = v[i]; v[i] = v[j]; v[j] = t }
      return v[int((c + 1) / 2)]
    }
    END { for (key in k) { c = n[key]; s = ""; for (i = 1; i <= c; i++) s = s (i > 1 ? "," : "") lru[key, i]
      print key, mid(pss, key, c), mid(dirty, key, c), mid(adj, key, c), s } }' | sort
}

case "${1:-}" in
  state) state "$2" "${3:-300}" ;;
  runs)
    out=$(for _ in $(seq "${3:-3}"); do state "$2" "${4:-300}"; done)
    echo "$out"; echo "-- middle values (state process pss dirty adj lru-states)"; echo "$out" | middle ;;
  now) readings ;;
  start)
    for _ in 1 2 3; do
      a shell am force-stop $APP; sleep 2
      a shell am start -W -n $APP/.MainActivity | awk '/TotalTime/ { print $2 }'
      sleep 6
    done ;;
  battery-reset) a shell dumpsys batterystats --reset; echo "now unplug the phone and use it normally" ;;
  battery)
    uid=$(a shell cmd package list packages -U $APP | sed -n "s/.*package:$APP uid:\([0-9]*\).*/\1/p")
    a shell dumpsys batterystats --charged $APP | grep -E -i "Estimated power use|Capacity|Computed drain|  UID u0a$((uid - 10000))|Wake lock|wakelock|Mobile radio active|Foreground service" | head -40 ;;
  *) sed -n 2,26p "$0"; exit 1 ;;
esac
