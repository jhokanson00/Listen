#!/usr/bin/env bash
# Builds Listen.app into ./build. Usage: scripts/build-app.sh [release|debug]
# LISTEN_UNIVERSAL=1 builds for Apple silicon and Intel; LISTEN_SIGN_IDENTITY picks the
# signing identity.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
if [ "${LISTEN_UNIVERSAL:-0}" = 1 ]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
else
  ARCH_FLAGS=()
fi
swift build -c "$CONFIG" --product Listen ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/Listen.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/Listen" "$APP/Contents/MacOS/Listen"
# The only library loaded through @rpath is Sparkle, from inside the app. SwiftPM also
# adds its toolchain folder and @loader_path, which would be searched before it; remove
# everything but the app's Frameworks folder and the system's Swift libraries.
otool -l "$APP/Contents/MacOS/Listen" \
  | awk '/cmd LC_RPATH/ { getline; getline; sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print }' \
  | sort -u \
  | while IFS= read -r rpath; do
      case "$rpath" in
        "@executable_path/../Frameworks" | /usr/lib/swift) ;;
        *) install_name_tool -delete_rpath "$rpath" "$APP/Contents/MacOS/Listen" ;;
      esac
    done
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Sparkle (updates). Listen isn't sandboxed, so Sparkle's XPC services aren't needed.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
cp -R "$BIN_DIR/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"

# Signing identity: LISTEN_SIGN_IDENTITY if set, else a Developer ID, else a local
# identity so macOS remembers the Microphone and Accessibility permissions across
# rebuilds, else ad-hoc.
IDENTITY="${LISTEN_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
    | awk -F'"' '/Developer ID Application/ { print $2; exit }')"
fi
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
    | awk -F'"' '/Pane Local Signing|Veil Local Signing|Apple Development/ { print $2; exit }')"
fi

# Hardened runtime always, so local builds behave like a notarized release. A secure
# timestamp only works with Apple-issued identities.
SIGN=(codesign --force --options runtime --sign "${IDENTITY:--}")
ENTITLEMENTS=Resources/Listen.entitlements
case "$IDENTITY" in
  "Developer ID Application"*) SIGN+=(--timestamp) ;;
  "Apple Development"*) ;;
  *)
    # Without an Apple Team ID the runtime refuses to load Sparkle.framework, so ad-hoc
    # and self-signed local builds allow libraries signed by anyone. Never in a release:
    # the release kit re-signs with the committed entitlements and refuses this one.
    ENTITLEMENTS="build/Listen-local.entitlements"
    cp Resources/Listen.entitlements "$ENTITLEMENTS"
    /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$ENTITLEMENTS"
    ;;
esac

# Inside out: Sparkle's helpers, the framework, then the app.
"${SIGN[@]}" "$SPARKLE/Versions/B/Autoupdate"
"${SIGN[@]}" "$SPARKLE/Versions/B/Updater.app"
"${SIGN[@]}" "$SPARKLE"
"${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"

# No API key may ever ship inside Listen: people bring their own.
scripts/check-no-keys.sh "$APP"

if [ -n "$IDENTITY" ]; then
  echo "Signed with: $IDENTITY"
else
  echo "Signed ad-hoc. Permissions may be asked for again after each rebuild."
fi
echo "Built $APP"
