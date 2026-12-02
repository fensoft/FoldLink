#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
exec xcodebuild -project FoldLink.xcodeproj -scheme FoldLink -configuration "${CONFIGURATION:-Debug}" -derivedDataPath "${FOLDLINK_BUILD_DIR:-$PWD/build}" "$@" build
