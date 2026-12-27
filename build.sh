#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT/fluidity"
xcodebuild \
  -project Fluidity.xcodeproj \
  -target Fluidity \
  -sdk iphoneos \
  -configuration Release \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ARCHS=arm64e \
  ONLY_ACTIVE_ARCH=NO \
  OTHER_CFLAGS='-DFLUIDITY_OLD_SDK_HEADERS' \
  CONFIGURATION_BUILD_DIR="$ROOT/build/out" \
  build
APP="$ROOT/build/out/Fluidity.app"
echo "App: $APP"
codesign --force --sign - --timestamp=none "$APP"
mkdir -p "$ROOT/build/Payload"
rm -rf "$ROOT/build/Payload/Fluidity.app"
cp -R "$APP" "$ROOT/build/Payload/"
cd "$ROOT/build"
rm -f Fluidity.ipa Cyanide.ipa
zip -qry Fluidity.ipa Payload
cp Fluidity.ipa Cyanide.ipa
