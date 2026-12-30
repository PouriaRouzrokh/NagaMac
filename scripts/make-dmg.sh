#!/bin/bash
# Builds the download for a release: build.noindex/Naga-Mac.dmg, with the app for Apple silicon and Intel. Needs uv (brew install uv).
# With a Developer ID, set SIGN_IDENTITY, and NOTARY_PROFILE to the name given to "xcrun notarytool store-credentials".
# People can then open the app without the detour through System Settings, so remove that step from the README and dmg-background.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
DMG=build.noindex/Naga-Mac.dmg
scripts/build-app.sh --universal
swift scripts/dmg-background.swift build.noindex/background.tiff
rm -f "$DMG"
uvx dmgbuild@2.0.0 -s scripts/dmg-settings.py "Naga Mac" "$DMG"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi
rm -rf "build.noindex/Naga Mac.app"
shasum -a 256 "$DMG"
