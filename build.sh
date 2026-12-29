#!/bin/bash
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
# Use the checkout token for build-app.py's gh fallback if nightly.link 5xxs.
if [ -z "${GH_TOKEN:-}" ]; then
  EXTRA=$(git -C "$REPO_DIR" config --get http.https://github.com/.extraheader 2>/dev/null || true)
  if [ -n "$EXTRA" ]; then
    TOK=$(printf '%s' "$EXTRA" | awk '{print $NF}' | base64 -d 2>/dev/null | cut -d: -f2 || true)
    if [ -n "$TOK" ]; then export GH_TOKEN="$TOK"; fi
  fi
fi
WORK=/tmp/ashell-krw-build
ASHELL_SHA=f3ccaa5023adf8e9c8a24350a565deed5acb9988
SWIFTTERM_SHA=f151e9fccb102e2bd0250ec29e4652edcd141f5b
rm -rf "$WORK"; mkdir -p "$WORK"

if [ -d /Applications/Xcode_26.6.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
fi
echo "DEVELOPER_DIR=${DEVELOPER_DIR:-<default>}"
xcodebuild -version || true
ls /Applications 2>/dev/null | grep -i '^Xcode' || true

if ! command -v uv >/dev/null 2>&1; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$PATH"
fi
uv --version

echo "== download a-Shell"
curl -fsSL "https://codeload.github.com/vddhFf/a-shell/tar.gz/$ASHELL_SHA" -o "$WORK/ashell.tar.gz"
mkdir -p "$WORK/ashell"
tar xzf "$WORK/ashell.tar.gz" -C "$WORK/ashell" --strip-components=1

echo "== download SwiftTerm"
curl -fsSL "https://codeload.github.com/holzschu/SwiftTerm/tar.gz/$SWIFTTERM_SHA" -o "$WORK/swiftterm.tar.gz"
rm -rf "$WORK/ashell/SwiftTerm"; mkdir -p "$WORK/ashell/SwiftTerm"
tar xzf "$WORK/swiftterm.tar.gz" -C "$WORK/ashell/SwiftTerm" --strip-components=1

echo "== place terminus + kernelcache"
cp -R "$REPO_DIR/Cyanide/terminus" "$WORK/ashell/terminus"
curl -fsSL "https://github.com/vddhFf/Cyanide-Terminus/releases/download/ashell-24b156-kc/kernelcache" -o "$WORK/kernelcache"
KCSIZE=$(stat -f%z "$WORK/kernelcache")
echo "kernelcache=$KCSIZE bytes"
[ "$KCSIZE" = "21269765" ] || { echo "kernelcache size mismatch"; exit 1; }

python3 "$REPO_DIR/ashell-tools/patch_ashell.py" "$WORK/ashell"

echo "== compile KRW static library"
SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDKROOT=$SDKROOT"
COMMON=(-arch arm64 -isysroot "$SDKROOT" -miphoneos-version-min=15.0 -fblocks -O0 -g0)
INCS=(-I"$WORK/ashell/terminus/sources/krw" -I"$WORK/ashell/terminus/sources/kaslr" -I"$WORK/ashell/terminus/third_party/libgrabkernel2/include" -I"$WORK/ashell/terminus/third_party/partial/include")
mkdir -p "$WORK/obj"
compile_objc() {
  f="$1"
  echo "compile $f"
  xcrun --sdk iphoneos clang "${COMMON[@]}" -fobjc-arc -fmodules "${INCS[@]}" -c "$f" -o "$WORK/obj/$(basename "$f" .m).o"
}
compile_c() {
  f="$1"
  echo "compile $f"
  xcrun --sdk iphoneos clang "${COMMON[@]}" "${INCS[@]}" -c "$f" -o "$WORK/obj/$(basename "$f" .c).o"
}
compile_objc "$WORK/ashell/terminus/sources/krw/krw.m"
compile_objc "$WORK/ashell/terminus/sources/krw/krw_api.m"
compile_objc "$WORK/ashell/terminus/sources/krw/hwx_layout.m"
compile_objc "$WORK/ashell/terminus/sources/krw/target_profile.m"
compile_objc "$WORK/ashell/terminus/sources/krw/transport.m"
compile_objc "$WORK/ashell/terminus/sources/krw/libkrw_conformance.m"
compile_objc "$WORK/ashell/terminus/third_party/libgrabkernel2/src/grabkernel.m"
compile_objc "$WORK/ashell/terminus/third_party/libgrabkernel2/src/appledb.m"
compile_objc "$WORK/ashell/terminus/third_party/libgrabkernel2/src/utils.m"
compile_objc "$WORK/ashell/terminus/third_party/partial/src/partial.m"
compile_objc "$REPO_DIR/ashell-tools/krwcmd.m"
compile_c "$WORK/ashell/terminus/sources/kaslr/kaslr_slide.c"
compile_c "$WORK/ashell/terminus/sources/kaslr/leak.c"
xcrun libtool -static -o "$WORK/libkrwcmd.a" "$WORK/obj/"*.o
ls -l "$WORK/libkrwcmd.a"

python3 "$REPO_DIR/ashell-tools/patch_project.py" "$WORK/ashell/a-Shell.xcodeproj/project.pbxproj" "$WORK/libkrwcmd.a"
mkdir -p "$WORK/fakebin"
cat > "$WORK/fakebin/git" <<'EOS'
#!/bin/sh
if [ "$1" = "submodule" ]; then exit 0; fi
exec /usr/bin/git "$@"
EOS
chmod +x "$WORK/fakebin/git"

echo "== build a-Shell-mini"
cd "$WORK/ashell"
PATH="$WORK/fakebin:$PATH" uv run ci/build-app.py build a-Shell-mini device

APP="$WORK/ashell/.build/app/a-Shell-mini-device/Build/Products/Debug-iphoneos/a-Shell-mini.app"
echo "APP=$APP"
test -d "$APP"

echo "== install resources"
cp "$WORK/ashell/terminus/resources/read_template.hwx" "$APP/"
cp "$WORK/ashell/terminus/resources/write_max_template.hwx" "$APP/"
cp "$WORK/ashell/terminus/resources/write_exact6_template.hwx" "$APP/"
cp "$WORK/ashell/terminus/resources/zero_template.hwx" "$APP/"
cp "$WORK/kernelcache" "$APP/kernelcache"
python3 "$REPO_DIR/ashell-tools/patch_plist.py" "$APP"
ls -l "$APP" | head -40
nm -gU "$APP/a-Shell-mini" 2>/dev/null | grep -E '_(krw|kread|kfind|kdump|kslide|kbase)_main$' || true

echo "== package IPA"
rm -rf "$WORK/Payload"; mkdir -p "$WORK/Payload"
cp -R "$APP" "$WORK/Payload/"
mkdir -p "$REPO_DIR/build"
rm -f "$REPO_DIR/build/Cyanide.ipa"
( cd "$WORK" && zip -qry "$REPO_DIR/build/Cyanide.ipa" Payload )
ls -lh "$REPO_DIR/build/Cyanide.ipa"
echo "DONE"
