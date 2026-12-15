#!/bin/bash
# SIPPhone'ni shu Mac uchun build qilib /Applications papkasiga o'rnatadi.
# Apple Developer hisobi kerak emas ("Sign to Run Locally" — mahalliy imzo).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd "$ROOT"
if [ ! -d Vendor/PJSIP.xcframework ]; then ./scripts/build-pjsip.sh; fi
xcodebuild -project SIPPhone.xcodeproj -scheme SIPPhone-macOS -configuration Release \
  -derivedDataPath build.noindex/release CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  build | grep -E 'error:|BUILD'
rm -rf /Applications/SIPPhone.app
cp -R build.noindex/release/Build/Products/Release/SIPPhone.app /Applications/
echo "Tayyor: /Applications/SIPPhone.app"
open /Applications/SIPPhone.app
