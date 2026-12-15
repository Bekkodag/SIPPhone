#!/bin/bash
# Builds a universal (Apple silicon + Intel) Release of SIP-phone for macOS and
# packs it into dist/SIP-phone-<version>.dmg (drag to Applications).
#
# Without a paid Apple Developer account the app is only ad-hoc signed, not
# notarized: on first launch macOS asks to confirm it (see docs/MAC_ORNATISH.md).
# With an account, set SIGN_ID="Developer ID Application: …" and NOTARY_PROFILE
# (xcrun notarytool store-credentials) to sign and notarize.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd "$ROOT"
[ -d Vendor/PJSIP.xcframework ] || ./scripts/build-pjsip.sh

SIGN_ID=${SIGN_ID:--}
DD=build.noindex/dmg
xcodebuild -project SIPPhone.xcodeproj -scheme SIPPhone-macOS -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DD" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="$SIGN_ID" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  OTHER_CODE_SIGN_FLAGS="--timestamp" build | grep -E 'error:|BUILD'

APP="$DD/Build/Products/Release/SIPPhone.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
STAGE=build.noindex/dmg-stage
rm -rf "$STAGE" && mkdir -p "$STAGE" dist
cp -R "$APP" "$STAGE/SIP-phone.app"
ln -s /Applications "$STAGE/Applications"
OUT="dist/SIP-phone-$VERSION.dmg"
rm -f "$OUT"
hdiutil create -volname "SIP-phone $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT" >/dev/null

if [ "$SIGN_ID" != "-" ]; then
  codesign --sign "$SIGN_ID" --timestamp "$OUT"
  [ -n "${NOTARY_PROFILE:-}" ] && xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait && xcrun stapler staple "$OUT"
fi
echo "OK: $OUT ($(lipo -archs "$APP/Contents/MacOS/SIPPhone"))"
