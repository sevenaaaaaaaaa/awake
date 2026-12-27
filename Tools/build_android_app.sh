#!/bin/bash
set -euo pipefail
# 出 Android release APK：Awake-<版本>-android-arm64.apk + .sha256，放到 dist-android/。
#
# 环境：Android SDK / NDK、rustup 的 Android 目标、JDK 17（Gradle 要）。
# 签名：keystore 在仓库外，路径与口令写在 gen/android/app/key.properties（gitignore）。
AWAKE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$AWAKE_ROOT"

# Android 目标只装在 rustup 工具链里：这台机器 PATH 上排在前面的是 Homebrew Rust，
# 它的 sysroot 没有 aarch64-linux-android，不切过去会在链接前就报找不到 std。
export PATH="$HOME/.cargo/bin:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  ANDROID_NDK_HOME="$(ls -d "$ANDROID_HOME/ndk/"* 2>/dev/null | sort -V | tail -1)"
fi
export ANDROID_NDK_HOME
if [ -z "${JAVA_HOME:-}" ]; then
  for candidate in /opt/homebrew/opt/openjdk@17 /opt/homebrew/opt/openjdk; do
    if [ -x "$candidate/bin/java" ]; then
      export JAVA_HOME="$candidate"
      break
    fi
  done
fi
[ -n "${JAVA_HOME:-}" ] || { echo "找不到 JDK 17：设 JAVA_HOME 或装 openjdk@17" >&2; exit 1; }
export PATH="$JAVA_HOME/bin:$PATH"

AWAKE_ANDROID_VERSION="$(node -p "require('./ui/package.json').version")"
AWAKE_APP_DIR="$AWAKE_ROOT/rust/crates/awake-app"
AWAKE_OUT_DIR="$AWAKE_ROOT/dist-android"
AWAKE_APK_NAME="Awake-$AWAKE_ANDROID_VERSION-android-arm64.apk"
AWAKE_RELEASE_DIR="$AWAKE_APP_DIR/gen/android/app/build/outputs/apk/universal/release"
AWAKE_BUILD_TOOLS="$ANDROID_HOME/build-tools/$(ls "$ANDROID_HOME/build-tools" | sort -V | tail -1)"

if [ ! -f "$AWAKE_APP_DIR/gen/android/app/key.properties" ]; then
  echo "缺少 gen/android/app/key.properties：release APK 必须签名，见 docs/release-playbook.md" >&2
  exit 1
fi

npm run build --prefix ui

(cd "$AWAKE_APP_DIR" && cargo-tauri android build --apk -t aarch64 --ci)

if [ -f "$AWAKE_RELEASE_DIR/app-universal-release.apk" ]; then
  AWAKE_BUILT="$AWAKE_RELEASE_DIR/app-universal-release.apk"
else
  echo "release APK 没有签名（产物：$(ls "$AWAKE_RELEASE_DIR" 2>/dev/null | tr '\n' ' ')）：检查 key.properties 与 keystore" >&2
  exit 1
fi

mkdir -p "$AWAKE_OUT_DIR"
cp "$AWAKE_BUILT" "$AWAKE_OUT_DIR/$AWAKE_APK_NAME"

# 不签名、不对齐的包装不上：当场验，验不过就不留产物。
"$AWAKE_BUILD_TOOLS/apksigner" verify --print-certs "$AWAKE_OUT_DIR/$AWAKE_APK_NAME" | head -3
"$AWAKE_BUILD_TOOLS/aapt2" dump badging "$AWAKE_OUT_DIR/$AWAKE_APK_NAME" | grep -E "^package:"
shasum -a 256 "$AWAKE_OUT_DIR/$AWAKE_APK_NAME" > "$AWAKE_OUT_DIR/$AWAKE_APK_NAME.sha256"
printf 'APK: %s\n' "$AWAKE_OUT_DIR/$AWAKE_APK_NAME"
