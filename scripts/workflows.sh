#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CLI="${FOLDLINK_CLI:-$PWD/build/Build/Products/Debug/FoldLink.app/Contents/MacOS/foldlink_bindmount}"
[ "${FOLDLINK_INTEGRATION:-}" = 1 ] || { echo 'Set FOLDLINK_INTEGRATION=1 to run disposable mounted workflows.' >&2; exit 64; }
[ -x "$CLI" ] || { echo "Missing CLI: $CLI" >&2; exit 1; }
mkdir -p .build/mounted-tests
xcrun clang -Wall -Wextra -Werror -mmacosx-version-min=26.0 Tests/MountedTests/workflows.c -o .build/mounted-tests/workflows
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/foldlink-workflows.XXXXXX")"
touch "$ROOT/.foldlink-test-root"
cleanup() {
  result=$?
  trap - EXIT
  "$PWD/scripts/integration-cleanup.sh" "$ROOT" "$CLI" || exit 1
  exit "$result"
}
trap cleanup EXIT
mkdir "$ROOT/source" "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"
"$CLI" mount "$ROOT/source" "$ROOT/view-a"
# Keep test Git behavior independent of personal hooks, filters, aliases and signing.
unset GIT_DIR GIT_COMMON_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY
unset GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
unset GIT_NAMESPACE GIT_CEILING_DIRECTORIES
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_COUNT=0
git_workflow() (
set -e
repo="$ROOT/view-a/workflow-repo"
git -c init.templateDir= init --object-format=sha1 -b main "$repo" >/dev/null
git -C "$repo" config user.name 'FoldLink tests'
git -C "$repo" config user.email 'tests@example.invalid'
git -C "$repo" config commit.gpgsign false
git -C "$repo" config gc.auto 0
printf 'main content\n' > "$repo/tracked.txt"
git -C "$repo" add tracked.txt
git -C "$repo" commit -qm initial
git -C "$repo" checkout -qb feature
printf 'feature content\n' > "$repo/tracked.txt"
git -C "$repo" commit -qam feature
git -C "$repo" checkout -q main
[ "$(cat "$repo/tracked.txt")" = 'main content' ]
git -C "$repo" checkout -q feature
[ "$(cat "$repo/tracked.txt")" = 'feature content' ]
[ -z "$(git -C "$repo" status --porcelain)" ]
git -C "$repo" fsck --strict
echo 'PASS Git init, add, commit, branch checkout, clean status and fsck'
)
result=0
# A workflow failure must not prevent the independent probes from running.
set +e
git_workflow
git_status=$?
set -e
if [ "$git_status" != 0 ]; then echo 'FAIL Git workflow (continuing independent checks)' >&2; result=1; fi
compiler_workflow() (
set -e
printf '#include <stdio.h>\nint main(void) { puts("FoldLink compiler workflow"); return 0; }\n' > "$ROOT/view-a/workflow-code.c"
xcrun clang -Wall -Wextra -Werror "$ROOT/view-a/workflow-code.c" -o "$ROOT/view-a/workflow-program"
[ "$("$ROOT/view-a/workflow-program")" = 'FoldLink compiler workflow' ]
echo 'PASS compile, link and execute through mounted path'
)
set +e
compiler_workflow
compiler_status=$?
set -e
if [ "$compiler_status" != 0 ]; then echo 'FAIL compiler/execution workflow (continuing independent checks)' >&2; result=1; fi
.build/mounted-tests/workflows "$ROOT/source" "$ROOT/view-a" "$CLI" || result=1
# Executable vnode teardown may briefly outlive the test process. Retry only
# normal unmounts; a holder that remains keeps the marked fixture intact.
unmounted=0
for delay in 0 1 2; do
  sleep "$delay"
  if "$CLI" unmount "$ROOT/view-a"; then unmounted=1; break; fi
done
[ "$unmounted" = 1 ] || exit 1
[ "$result" = 0 ] || exit 1
echo 'Mounted workflow checks passed; this does not establish source/view coherence.'
