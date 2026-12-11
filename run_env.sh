#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-amd64}"
if [[ -z "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" && -d /var/tmp/nexasis-android-sdk/platforms/android-36 ]]; then
  ANDROID_HOME=/var/tmp/nexasis-android-sdk
fi
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/tmp/android-sdk}}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
if [[ -z "${FLUTTER_ROOT:-}" ]]; then
  if [[ -x ../flutter/bin/flutter ]]; then
    FLUTTER_ROOT="$(cd ../flutter && pwd)"
  else
    FLUTTER_ROOT="$PWD/flutter"
  fi
fi
export FLUTTER_ROOT
export PATH="$FLUTTER_ROOT/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$JAVA_HOME/bin:$PATH"

exec "$@"
