#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/cache .build/clang
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang"
SWIFT="${SWIFT:-$(xcrun --find swift)}"
exec "$SWIFT" test --disable-sandbox --cache-path "$PWD/.build/cache" "$@"
