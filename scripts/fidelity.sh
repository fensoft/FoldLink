#!/bin/bash
# Opt-in mounted probe. Exit 2 means measured limits in strict mode, 1 means failure.
set -euo pipefail
cd "$(dirname "$0")/.."
CLI="${FOLDLINK_CLI:-$PWD/build/Build/Products/Debug/FoldLink.app/Contents/MacOS/foldlink_bindmount}"
[ "${FOLDLINK_INTEGRATION:-}" = 1 ] || { echo 'Set FOLDLINK_INTEGRATION=1 to run mounted fidelity tests.' >&2; exit 64; }
[ -x "$CLI" ] || { echo "Missing CLI: $CLI" >&2; exit 1; }
mkdir -p .build/mounted-tests
xcrun clang -Wall -Wextra -Werror Tests/MountedTests/fidelity.c -o .build/mounted-tests/fidelity
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/foldlink-fidelity.XXXXXX")"
touch "$ROOT/.foldlink-test-root"
cleanup() {
  status=$?
  trap - EXIT
  "$PWD/scripts/integration-cleanup.sh" "$ROOT" "$CLI" || exit 1
  exit "$status"
}
trap cleanup EXIT
mkdir "$ROOT/source" "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"
mkfile 4k "$ROOT/source/fidelity-file"
printf before > "$ROOT/source/fidelity-cache"
chmod +a "$(id -un) allow read,write" "$ROOT/source/fidelity-file"
"$CLI" mount "$ROOT/source" "$ROOT/view-a"
status=0
.build/mounted-tests/fidelity "$ROOT/source" "$ROOT/view-a" probe || status=$?
[ "$status" = 0 ] || [ "$status" = 2 ] || exit "$status"
"$CLI" unmount "$ROOT/view-a"
"$CLI" mount "$ROOT/source" "$ROOT/view-a"
.build/mounted-tests/fidelity "$ROOT/source" "$ROOT/view-a" after-remount
"$CLI" unmount "$ROOT/view-a"
if [ "$status" = 2 ]; then
  echo 'Measured platform/build limits above; this is not a full-fidelity pass.'
  [ "${FOLDLINK_REQUIRE_FIDELITY:-0}" != 1 ] || exit 2
fi
