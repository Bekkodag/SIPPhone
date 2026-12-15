#!/bin/bash
# Builds Vendor/PJSIP.xcframework (iOS device, iOS simulator, macOS) from pjproject 2.18
# using pjproject's own build/apple/build-xcframework.sh.
# Requires: Xcode, cmake (brew install cmake). Takes ~5-10 minutes.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PJ_VERSION=${PJ_VERSION:-2.18}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

cd "$ROOT/Vendor"
if [ ! -d pjproject ]; then
  git clone --depth 1 --branch "$PJ_VERSION" https://github.com/pjsip/pjproject.git
fi
SLICES="ios-device ios-simulator macos" \
IOS_DEPLOYMENT_TARGET=16.0 MACOS_DEPLOYMENT_TARGET=13.0 \
OUTDIR="$ROOT/Vendor/pjsip-out" \
  pjproject/build/apple/build-xcframework.sh

rm -rf "$ROOT/Vendor/PJSIP.xcframework"
mv "$ROOT/Vendor/pjsip-out/dist/PJSIP.xcframework" "$ROOT/Vendor/PJSIP.xcframework"
echo "OK: $ROOT/Vendor/PJSIP.xcframework"
