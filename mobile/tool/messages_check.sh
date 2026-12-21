#!/usr/bin/env bash
# Checks on a real Android that messages from a Chosen chat are kept by the `:messages` process while Karen's
# app is swiped away, and after a reboot, that her app can read them and the notifications, and that a reply
# reaches the chat. Build first:
#   flutter build apk --debug --target-platform android-x64 -t integration_test/messages_app.dart
#   tool/fake_whatsapp/build.sh    (a stand-in WhatsApp: posts chat notifications, logs the replies it gets)
# It installs a debug app and a fake WhatsApp: use an emulator, not a phone.
set -u
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi
cd "$(dirname "$0")/.."
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@" | tr -d '\r'; }
post() { # a message in the "Class group" chat of the fake WhatsApp
  a shell am broadcast -f 0x20 -n com.whatsapp/.Post --es chat "Class group" --es sender Rahul --es text "'$1'" >/dev/null
}
launch() { # starts the check app and shows what it read
  a logcat -c; a shell am start -W -n $APP/.MainActivity >/dev/null
  for _ in $(seq 30); do a logcat -d | grep -q "\[msg-loop\] done" && break; sleep 1; done
  a logcat -d | grep -oE "\[msg-loop\].*|FakeWhatsApp.*"; }
processes() { echo "processes: $(a shell ps -A -o NAME | grep $APP | tr '\n' ' ')"; }
swipe_away() { # removes Karen's task, as a swipe in Recents does
  local task
  task=$(a shell am stack list 2>/dev/null | grep -oE "taskId=[0-9]+: $APP/" | grep -oE "[0-9]+" | head -1)
  [ -z "$task" ] && task=$(a shell dumpsys activity recents | grep -E "A=[0-9]+:$APP" | grep -oE "#[0-9]+" | tr -d '#' | head -1)
  a shell am stack remove "$task" >/dev/null 2>&1 || a shell cmd activity remove-task "$task" >/dev/null 2>&1
  a shell input keyevent KEYCODE_HOME
}

a install -r tool/fake_whatsapp/fake-whatsapp.apk >/dev/null || exit 1
a shell pm grant com.whatsapp android.permission.POST_NOTIFICATIONS
a install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null || exit 1
a shell cmd notification allow_listener $APP/$APP.messages.KarenNotificationListener
a shell cmd notification post -S bigtext "Bank" "OTP 482913 for your login" >/dev/null # never read out
echo "== first start: Class group becomes a Chosen chat"; launch
post "lab record due Friday"; sleep 2
echo "== swiped away"; swipe_away; sleep 5; processes
post "viva moved to Monday"; sleep 3
echo "== opened again"; launch
echo "== rebooting"; a reboot; a wait-for-device
until [ "$(a shell getprop sys.boot_completed)" = 1 ]; do sleep 3; done; sleep 20
a shell input keyevent KEYCODE_WAKEUP; a shell wm dismiss-keyguard; processes
post "bring the ID card"; sleep 5
echo "== opened after the reboot"; launch
