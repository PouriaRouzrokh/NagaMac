#!/bin/bash
# Builds "Naga Mac.app" into build.noindex/.
#   --install    replaces the copy in /Applications and opens it
#   --universal  builds for Apple silicon and Intel, as the releases are
# SIGN_IDENTITY="Developer ID Application: …" signs it for other people's Macs. Without it the app is signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}" IDENTITY="${SIGN_IDENTITY:--}" ARCHS="$(uname -m)" INSTALL=""
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --universal) ARCHS="arm64 x86_64" ;;
    *) echo "Unknown option $arg" >&2; exit 1 ;;
  esac
done

APP="build.noindex/Naga Mac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BINARIES=()
JOBS=()
for arch in $ARCHS; do
  # The other architecture gets its own folder, so both can build at once.
  FOLDER=.build; [[ "$arch" == "$(uname -m)" ]] || FOLDER=".build/$arch"
  swift build -c "$CONFIG" --product NagaMac --triple "$arch-apple-macosx14.0" --scratch-path "$FOLDER" & JOBS+=($!)
  BINARIES+=("$FOLDER/$arch-apple-macosx/$CONFIG/NagaMac")
done
for job in "${JOBS[@]}"; do wait "$job"; done
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/NagaMac"
[[ "$CONFIG" == release ]] && strip -Sx "$APP/Contents/MacOS/NagaMac"
cp Info.plist "$APP/Contents/Info.plist"
swift scripts/make-icon.swift build.noindex/AppIcon.iconset
iconutil -c icns build.noindex/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
if [[ "$IDENTITY" == "-" ]]; then codesign --force --sign - "$APP"; else codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"; fi

if [[ -n "$INSTALL" ]]; then
  osascript -e 'tell application id "com.pouria.nagamac" to quit' 2>/dev/null || true
  sleep 1
  rm -rf "/Applications/Naga Mac.app"
  cp -R "$APP" /Applications/
  rm -rf "$APP"
  open "/Applications/Naga Mac.app"
fi
