#!/bin/zsh
# Sends a signed DMG to Apple for notarization and staples the ticket, so it opens on any Mac
# without warnings. Needs an Apple Developer account.
#
# One-time setup (stores the password in your Keychain, not in this repo):
#   xcrun notarytool store-credentials grabbit --apple-id <you@example.com> --team-id <TEAMID>
#
# Then:
#   GRABBIT_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh --dmg
#   scripts/notarize.sh build/Grabbit-<version>.dmg
set -euo pipefail
dmg=${1:?Usage: scripts/notarize.sh build/Grabbit-<version>.dmg}
profile=${GRABBIT_NOTARY_PROFILE:-grabbit}
codesign --verify "$dmg" 2>/dev/null || { echo "Sign the DMG first (set GRABBIT_SIGN_IDENTITY when building)."; exit 1; }
xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature -v "$dmg"
echo "Notarized: $dmg"
