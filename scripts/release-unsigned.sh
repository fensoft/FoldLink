#!/bin/bash
# Compile/package only. This never signs, notarizes, installs or publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION=Release scripts/build.sh -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
APP="${FOLDLINK_BUILD_DIR:-$PWD/build}/Build/Products/Release/FoldLink.app"
for executable in "$APP/Contents/MacOS/FoldLinkApp" "$APP/Contents/MacOS/foldlink_bindmount" "$APP/Contents/Extensions/FoldLinkFS.appex/Contents/MacOS/FoldLinkFS"; do
  lipo "$executable" -verify_arch arm64 x86_64
done
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Unexpected version; refusing archive filename.' >&2; exit 1; }
mkdir -p artifacts
archive="$PWD/artifacts/FoldLink-$version-unsigned.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$archive"
(cd artifacts && shasum -a 256 "$(basename "$archive")" > "$(basename "$archive").sha256")
printf 'Unsigned universal build: %s\nNot an installable signed FSKit release.\n' "$archive"
