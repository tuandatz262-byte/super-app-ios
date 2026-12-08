#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-$(ls -d "$ANDROID_SDK"/build-tools/* | sort -V | tail -n 1)}"
PLATFORM_JAR="${ANDROID_PLATFORM_JAR:-$(ls -d "$ANDROID_SDK"/platforms/android-* | sort -V | tail -n 1)/android.jar}"

OUT_DIR="$ROOT_DIR/build/android"
GEN_DIR="$OUT_DIR/gen"
OBJ_DIR="$OUT_DIR/obj"
DEX_DIR="$OUT_DIR/dex"
RES_FLAT="$OUT_DIR/res.zip"
UNSIGNED_APK="$OUT_DIR/SuperApp-unsigned.apk"
ALIGNED_APK="$OUT_DIR/SuperApp-aligned.apk"
SIGNED_APK="$ROOT_DIR/build/SuperApp-VN-Android-v2.9.0.apk"
KEYSTORE="${SUPERAPP_KEYSTORE:-$OUT_DIR/superapp-release.jks}"

echo "==> Android SDK: $ANDROID_SDK"
echo "==> Build-Tools: $BUILD_TOOLS"
echo "==> Platform JAR: $PLATFORM_JAR"

rm -rf "$GEN_DIR" "$OBJ_DIR" "$DEX_DIR" "$RES_FLAT" "$UNSIGNED_APK" "$ALIGNED_APK"
mkdir -p "$GEN_DIR" "$OBJ_DIR" "$DEX_DIR" "$(dirname "$SIGNED_APK")"

# 1. Compile Android resources with aapt2
"$BUILD_TOOLS/aapt2" compile \
  --dir "$SCRIPT_DIR/src/main/res" \
  -o "$RES_FLAT"

# 2. Link resources + AndroidManifest.xml -> R.java & base APK
"$BUILD_TOOLS/aapt2" link \
  -I "$PLATFORM_JAR" \
  --manifest "$SCRIPT_DIR/src/main/AndroidManifest.xml" \
  --java "$GEN_DIR" \
  -o "$UNSIGNED_APK" \
  "$RES_FLAT"

# 3. Compile Java sources -> bytecode (Java 11 target for Android API 26+)
JAVA_FILES=$(find "$SCRIPT_DIR/src/main/java" "$GEN_DIR" -name "*.java")
javac --release 11 \
  -encoding UTF-8 \
  -classpath "$PLATFORM_JAR" \
  -d "$OBJ_DIR" \
  $JAVA_FILES

# 4. Convert JVM bytecode -> Android DEX with d8
CLASS_FILES=$(find "$OBJ_DIR" -name "*.class")
"$BUILD_TOOLS/d8" \
  --release \
  --min-api 26 \
  --lib "$PLATFORM_JAR" \
  --output "$DEX_DIR" \
  $CLASS_FILES

# 5. Package classes.dex + optional Rust native JNI .so libraries into APK
(cd "$DEX_DIR" && zip -q -u "$UNSIGNED_APK" classes*.dex)
if [ -d "$SCRIPT_DIR/src/main/jniLibs" ]; then
  echo "==> Bundling Rust Core JNI native libraries (.so)..."
  mkdir -p "$OUT_DIR/native_stage/lib"
  cp -R "$SCRIPT_DIR/src/main/jniLibs/"* "$OUT_DIR/native_stage/lib/"
  (cd "$OUT_DIR/native_stage" && zip -q -r -u "$UNSIGNED_APK" lib)
fi

# 6. Zipalign on 4-byte boundary (required for Android 11+ / R+)
"$BUILD_TOOLS/zipalign" -f -p 4 "$UNSIGNED_APK" "$ALIGNED_APK"

# 7. Create signing keystore if missing and sign APK (v1 + v2 + v3)
if [ ! -f "$KEYSTORE" ]; then
  keytool -genkeypair -v \
    -keystore "$KEYSTORE" \
    -storetype PKCS12 \
    -alias superapp \
    -keyalg RSA \
    -keysize 2048 \
    -validity 10000 \
    -storepass superapp2026 \
    -keypass superapp2026 \
    -dname "CN=SuperApp VN, OU=Mobile, O=SuperAppVN, L=HCM, S=VN, C=VN" >/dev/null 2>&1
fi

"$BUILD_TOOLS/apksigner" sign \
  --v1-signing-enabled true \
  --v2-signing-enabled true \
  --v3-signing-enabled true \
  --ks "$KEYSTORE" \
  --ks-key-alias superapp \
  --ks-pass pass:superapp2026 \
  --key-pass pass:superapp2026 \
  --out "$SIGNED_APK" \
  "$ALIGNED_APK"

# 8. Verify APK signature
"$BUILD_TOOLS/apksigner" verify --verbose "$SIGNED_APK"
ls -lh "$SIGNED_APK"
echo "==> BUILD SUCCESS: $SIGNED_APK"
