#!/usr/bin/env bash
# Builds fake-whatsapp.apk without Gradle (javac, d8, aapt2, apksigner from the Android SDK). For emulators only.
set -eu
cd "$(dirname "$0")"
SDK="$LOCALAPPDATA/Android/Sdk"; BT="$SDK/build-tools/36.0.0"; JAR="$SDK/platforms/android-36/android.jar"
OUT=build; rm -rf $OUT; mkdir -p $OUT/classes $OUT/dex
javac -source 11 -target 11 -classpath "$JAR" -d $OUT/classes src/com/whatsapp/*.java 2>&1 | grep -v "warning: \[options\]" || true
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --lib "$JAR" --output $OUT/dex $OUT/classes/com/whatsapp/*.class
"$BT/aapt2.exe" link -o $OUT/base.apk -I "$JAR" --manifest AndroidManifest.xml
(cd $OUT/dex && zip -q ../base.apk classes.dex 2>/dev/null || jar uf ../base.apk classes.dex)
"$BT/zipalign.exe" -f 4 $OUT/base.apk $OUT/aligned.apk
"$BT/apksigner.bat" sign --ks "$USERPROFILE/.android/debug.keystore" --ks-pass pass:android --out fake-whatsapp.apk $OUT/aligned.apk
echo built "$(pwd)/fake-whatsapp.apk"
