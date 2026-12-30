#!/usr/bin/env bash
set -euo pipefail
# Set Android SDK + ECJ paths. This builds only a normal offline APK.
: "${BUILD_TOOLS:?Set BUILD_TOOLS to Android build-tools 34.0.0}"
: "${ANDROID_JAR:?Set ANDROID_JAR to Android 34 android.jar}"
: "${ECJ_JAR:?Set ECJ_JAR to Eclipse ECJ 3.38.0}"
: "${KEYSTORE:?Use the original signing keystore for updates}"
: "${KEY_PASSWORD_FILE:?Use a protected password file outside source}"
OUT="${1:?Output directory required}"
cd "$(dirname "$0")"
mkdir -p "$OUT/classes" "$OUT/dex" "$OUT/testclasses"
java -jar "$ECJ_JAR" -source 8 -target 8 -proc:none -cp "$ANDROID_JAR" -d "$OUT/classes" $(find java -name '*.java')
java -jar "$ECJ_JAR" -source 8 -target 8 -proc:none -d "$OUT/testclasses" java/org/firetvtidy/apps/VisibilityPolicy.java java/org/firetvtidy/apps/DeckModel.java java/org/firetvtidy/apps/FocusModel.java java/org/firetvtidy/apps/OrderModel.java java/org/firetvtidy/apps/DwellModel.java tests/OrderModelTest.java tests/VisibilityPolicyTest.java tests/DeckModelTest.java tests/FocusModelTest.java
java -cp "$OUT/testclasses" org.firetvtidy.apps.VisibilityPolicyTest
java -cp "$OUT/testclasses" org.firetvtidy.apps.DeckModelTest
java -cp "$OUT/testclasses" org.firetvtidy.apps.FocusModelTest
java -cp "$OUT/testclasses" org.firetvtidy.apps.OrderModelTest
"$BUILD_TOOLS/d8" --min-api 22 --lib "$ANDROID_JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
"$BUILD_TOOLS/aapt2" compile --dir res -o "$OUT/resources.zip"
"$BUILD_TOOLS/aapt2" link -o "$OUT/raw.apk" -I "$ANDROID_JAR" --manifest AndroidManifest.xml "$OUT/resources.zip"
(cd "$OUT/dex" && zip -jq "$OUT/raw.apk" classes.dex)
"$BUILD_TOOLS/zipalign" -f 4 "$OUT/raw.apk" "$OUT/aligned.apk"
"$BUILD_TOOLS/apksigner" sign --ks "$KEYSTORE" --ks-pass "file:$KEY_PASSWORD_FILE" --out "$OUT/Dwell.apk" "$OUT/aligned.apk"
"$BUILD_TOOLS/apksigner" verify --verbose --print-certs "$OUT/Dwell.apk"
"$BUILD_TOOLS/aapt" dump badging "$OUT/Dwell.apk"
