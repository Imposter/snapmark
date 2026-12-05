#!/bin/bash
# Builds SnapMark.app into ./build.
#
#   ./build.sh [--install] [--run]
#
# Environment:
#   SNAPMARK_VERSION        marketing version, e.g. 1.2.0 (default: from Info.plist)
#   SNAPMARK_BUILD          build number (default: 1)
#   SNAPMARK_UNIVERSAL=1    build arm64 + x86_64 (requires full Xcode)
#   SNAPMARK_SIGN_IDENTITY  codesign identity (default: ad-hoc "-")
set -euo pipefail
cd "$(dirname "$0")"

ARCH_FLAGS=()
if [ "${SNAPMARK_UNIVERSAL:-0}" = "1" ]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/SnapMark"

APP=build/SnapMark.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SnapMark"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ -n "${SNAPMARK_VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "${SNAPMARK_VERSION#v}" "$APP/Contents/Info.plist"
fi
plutil -replace CFBundleVersion -string "${SNAPMARK_BUILD:-1}" "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Signing:
#   SNAPMARK_SIGN_IDENTITY set → that identity (e.g. Developer ID in release CI)
#   CI                         → ad-hoc
#   local                      → the self-signed "SnapMark Development" identity, created on first build,
#                                so macOS keeps the Screen Recording permission across rebuilds
SIGN_FLAGS=(--force --options runtime)
SIGNED_WITH="ad-hoc"
if [ -n "${SNAPMARK_SIGN_IDENTITY:-}" ] && [ "$SNAPMARK_SIGN_IDENTITY" != "-" ]; then
  SIGN_FLAGS+=(--sign "$SNAPMARK_SIGN_IDENTITY" --timestamp)
  SIGNED_WITH="$SNAPMARK_SIGN_IDENTITY"
elif [ -z "${CI:-}" ] && [ "${SNAPMARK_SIGN_IDENTITY:-}" != "-" ]; then
  if ! DEV_ID=$(scripts/setup-dev-cert.sh --print-identity); then
    scripts/setup-dev-cert.sh
    DEV_ID=$(scripts/setup-dev-cert.sh --print-identity || true)
  fi
  if [ -n "${DEV_ID:-}" ]; then
    SIGN_FLAGS+=(--sign "$DEV_ID" --keychain "$HOME/Library/Keychains/snapmark-dev.keychain-db")
    SIGNED_WITH="SnapMark Development"
  else
    echo "warning: couldn't set up the development certificate; signing ad-hoc" >&2
    SIGN_FLAGS+=(--sign -)
  fi
else
  SIGN_FLAGS+=(--sign -)
fi
codesign "${SIGN_FLAGS[@]}" "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP"
echo "Signed with: $SIGNED_WITH"

VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
echo "Built $APP v$VERSION ($(lipo -archs "$APP/Contents/MacOS/SnapMark"), $(du -sh "$APP" | cut -f1))"

for arg in "$@"; do
  case "$arg" in
    --install)
      pkill -x SnapMark 2>/dev/null || true
      rm -rf /Applications/SnapMark.app
      cp -R "$APP" /Applications/
      APP=/Applications/SnapMark.app
      echo "Installed to $APP" ;;
    --run)
      pkill -x SnapMark 2>/dev/null || true
      open "$APP" ;;
  esac
done
