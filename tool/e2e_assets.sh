#!/usr/bin/env bash
# Generates the tiny signed APKs used by the integration tests.
#
# The APKs are manifest-only (no code), carry a known versionCode/versionName,
# and are never committed: they live under build/e2e_assets/.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"

if [ ! -d "$SDK/build-tools" ]; then
  echo "Android SDK build-tools not found under $SDK" >&2
  exit 1
fi
BUILD_TOOLS="$SDK/build-tools/$(ls "$SDK/build-tools" | sort -V | tail -1)"

if [ ! -d "$SDK/platforms" ]; then
  echo "Android SDK platforms not found under $SDK" >&2
  exit 1
fi
PLATFORM_JAR="$SDK/platforms/$(ls "$SDK/platforms" | grep -E '^android-[0-9]+$' | sort -V | tail -1)/android.jar"

AAPT2="$BUILD_TOOLS/aapt2"
ALIGN="$BUILD_TOOLS/zipalign"
APKSIGNER="$BUILD_TOOLS/apksigner"
KEYSTORE="$HOME/.android/debug.keystore"
BAD_KEYSTORE="$HOME/.android/obtainium-e2e-bad.keystore"
OUT_DIR="${1:-$REPO_DIR/build/e2e_assets}"

if [ ! -f "$KEYSTORE" ]; then
  echo "Creating a debug keystore at $KEYSTORE"
  keytool -genkeypair -v -keystore "$KEYSTORE" -storepass android \
    -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 \
    -validity 10000 -dname "CN=Android Debug,O=Android,C=US"
fi

if [ ! -f "$BAD_KEYSTORE" ]; then
  echo "Creating a mismatched e2e keystore at $BAD_KEYSTORE"
  keytool -genkeypair -v -keystore "$BAD_KEYSTORE" -storepass android \
    -alias bade2ekey -keypass android -keyalg RSA -keysize 2048 \
    -validity 10000 -dname "CN=Obtainium E2E Wrong Key,O=Obtainium,C=US"
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Two packages: the update suite updates testapp, and the install-ordering
# suite (#2611) uses testapp2 as a second, independently installable app.
declare -A PKG_NAMES=(
  [com.obtainium.e2etest]=testapp
  [com.obtainium.e2etest2]=testapp2
)

for pkg in "${!PKG_NAMES[@]}"; do
  prefix="${PKG_NAMES[$pkg]}"
  for v in 1 2; do
    cat > "$work/AndroidManifest-$prefix-$v.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="$pkg"
    android:versionCode="$v"
    android:versionName="$v">
    <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36" />
    <application android:label="E2E Test App" android:hasCode="false" />
</manifest>
EOF
    "$AAPT2" link -o "$work/unsigned-$prefix-$v.apk" \
      --manifest "$work/AndroidManifest-$prefix-$v.xml" \
      -I "$PLATFORM_JAR"
    "$ALIGN" -f -p 4 "$work/unsigned-$prefix-$v.apk" "$work/aligned-$prefix-$v.apk"
    "$APKSIGNER" sign --ks "$KEYSTORE" --ks-pass pass:android \
      --key-pass pass:android --ks-key-alias androiddebugkey \
      --out "$OUT_DIR/$prefix-v$v.apk" "$work/aligned-$prefix-$v.apk"
  done
done

for v in 1 2; do
  cat > "$work/AndroidManifest-archive-$v.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.obtainium.e2earchive"
    android:versionCode="$v"
    android:versionName="$v">
    <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36" />
    <application android:label="E2E Archive App" android:hasCode="false">
        <activity android:name="android.app.Activity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF
  "$AAPT2" link -o "$work/unsigned-archive-$v.apk" \
    --manifest "$work/AndroidManifest-archive-$v.xml" \
    -I "$PLATFORM_JAR"
  "$ALIGN" -f -p 4 "$work/unsigned-archive-$v.apk" "$work/aligned-archive-$v.apk"
  "$APKSIGNER" sign --ks "$KEYSTORE" --ks-pass pass:android \
    --key-pass pass:android --ks-key-alias androiddebugkey \
    --out "$OUT_DIR/archiveapp-v$v.apk" "$work/aligned-archive-$v.apk"
done

# Signature-verification fixture (#2922): the same package/version as
# testapp-v2.apk but signed with a different key, so updating an installed
# debug-signed package is rejected.
cat > "$work/AndroidManifest-testapp-badkey-v2.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.obtainium.e2etest"
    android:versionCode="2"
    android:versionName="2">
    <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36" />
    <application android:label="E2E Test App" android:hasCode="false" />
</manifest>
EOF
"$AAPT2" link -o "$work/unsigned-testapp-badkey-v2.apk" \
  --manifest "$work/AndroidManifest-testapp-badkey-v2.xml" \
  -I "$PLATFORM_JAR"
"$ALIGN" -f -p 4 "$work/unsigned-testapp-badkey-v2.apk" \
  "$work/aligned-testapp-badkey-v2.apk"
"$APKSIGNER" sign --ks "$BAD_KEYSTORE" --ks-pass pass:android \
  --key-pass pass:android --ks-key-alias bade2ekey \
  --out "$OUT_DIR/testapp-badkey-v2.apk" "$work/aligned-testapp-badkey-v2.apk"

# Fixtures for the HTML source's link extraction (issue #2816): the APK URL is
# only reachable via a relative <script src>, and inside the JS it is quoted
# and followed by code, which used to be swallowed into the URL.
PUBLIC_BASE_URL="${E2E_PUBLIC_BASE_URL:-http://10.0.2.2:8000}"
mkdir -p "$OUT_DIR/html" "$OUT_DIR/js"
cat > "$OUT_DIR/html/index.html" <<EOF
<!DOCTYPE html>
<html>
<head><title>Obtainium e2e HTML source</title></head>
<body>
<script src="/js/app.0334504e.js"></script>
</body>
</html>
EOF
cat > "$OUT_DIR/js/app.0334504e.js" <<EOF
window.__assets={apkUrl:"$PUBLIC_BASE_URL/srr230-b6.apk"}}),e("download-button-unstable",{attrs:{title1:"iOS v
Last modified: Thu. September 3rd, 2026 - 11:41pm
EOF
cp "$OUT_DIR/testapp-v2.apk" "$OUT_DIR/srr230-b6.apk"

"$AAPT2" dump badging "$OUT_DIR/testapp-v2.apk" | head -1
ls -la "$OUT_DIR"
