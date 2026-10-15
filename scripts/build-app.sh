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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Listen" "$APP/Contents/MacOS/Listen"
# Listen loads nothing through @rpath; drop the toolchain paths SwiftPM adds, keeping
# only the system's Swift libraries.
otool -l "$APP/Contents/MacOS/Listen" \
  | awk '/cmd LC_RPATH/ { getline; getline; sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print }' \
  | sort -u \
  | while IFS= read -r rpath; do
      [ "$rpath" = /usr/lib/swift ] || install_name_tool -delete_rpath "$rpath" "$APP/Contents/MacOS/Listen"
    done
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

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
SIGN=(codesign --force --options runtime --entitlements Resources/Listen.entitlements --sign "${IDENTITY:--}")
case "$IDENTITY" in
  "Developer ID Application"*) SIGN+=(--timestamp) ;;
esac
"${SIGN[@]}" "$APP"

if [ -n "$IDENTITY" ]; then
  echo "Signed with: $IDENTITY"
else
  echo "Signed ad-hoc. Permissions may be asked for again after each rebuild."
fi
echo "Built $APP"
