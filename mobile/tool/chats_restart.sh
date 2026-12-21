#!/usr/bin/env bash
# Checks on a real Android that Karen still knows the last Chat after being force-stopped, and that chat
# history from an older version moves into Chats. Build first:
#   flutter build apk --debug --target-platform android-x64 -t integration_test/chats_restart_app.dart
# It installs a debug app: use an emulator, not a phone with Karen on it.
set -u
ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"; DEV="${DEV:-emulator-5554}"; APP=com.koushik.anvi
cd "$(dirname "$0")/.."
a() { MSYS_NO_PATHCONV=1 "$ADB" -s "$DEV" "$@"; }
launch() { # waits until the question is saved, then shows what the Brain was sent
  a logcat -c; a shell am start -W -n $APP/.MainActivity >/dev/null
  for _ in $(seq 40); do a logcat -d | grep -q "\[chat-loop\] saved" && break; sleep 1; done
  a logcat -d | grep -oE "\[chat-loop\].*"; }
a install -r build/app/outputs/flutter-apk/app-debug.apk >/dev/null || exit 1
a shell pm clear $APP >/dev/null
OLD='{"settings":{"version":2},"history":[{"at":1766000000000,"you":"gold rate","karen":"15458","steps":[]}]}'
a shell "run-as $APP mkdir -p app_flutter"
printf '%s' "$OLD" | a shell "run-as $APP sh -c 'cat > app_flutter/karen_state.json'"
echo "== first start after updating"; launch
a shell am force-stop $APP; echo "== force-stopped, started again"; launch
echo "== files"; a shell "run-as $APP ls app_flutter/chats"
a shell "run-as $APP grep -c history app_flutter/karen_state.json"
