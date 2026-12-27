#!/usr/bin/env bash
# 用法：build-apk.sh dev|prod [debug|release]
#   dev  = 测试包（x86_64 模拟器，applicationId 带 .dev 后缀，可与正式版同装）
#   prod = 发布包（arm64 真机）
set -e
# 例：PF_DART_DEFINE="--dart-define=PF_DEV_REMOTE=true" ./build-apk.sh dev   → 连宿主机假 PF
FLAVOR="${1:?dev|prod}"; MODE="${2:-debug}"
export PATH="/d/sdk/flutter/bin:$PATH"
export PUB_HOSTED_URL=https://pub.flutter-io.cn FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
export ANDROID_HOME='D:\sdk\android-sdk' ANDROID_SDK_ROOT='D:\sdk\android-sdk'
cd "$(dirname "$0")/../../app"
case "$MODE" in
  debug)   flutter build apk --debug   --flavor "$FLAVOR" $PF_DART_DEFINE ;;
  release) flutter build apk --release --flavor "$FLAVOR" $PF_DART_DEFINE ;;
  *) echo "mode: debug|release" >&2; exit 2 ;;
esac
echo "APK: $(ls -1 build/app/outputs/flutter-apk/*-${FLAVOR}-${MODE}.apk 2>/dev/null | head -1)"
