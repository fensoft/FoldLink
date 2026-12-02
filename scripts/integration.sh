#!/bin/bash
# Opt-in: requires an installed, signed app and enabled FSKit extension.
set -euo pipefail
CLI="${FOLDLINK_CLI:-$(cd "$(dirname "$0")/.." && pwd)/build/Build/Products/Debug/FoldLink.app/Contents/MacOS/foldlink_bindmount}"
[ "${FOLDLINK_INTEGRATION:-}" = 1 ] || { echo 'Set FOLDLINK_INTEGRATION=1 to run real mount tests.' >&2; exit 64; }
[ -x "$CLI" ] || { echo "Missing CLI: $CLI" >&2; exit 1; }
"$CLI" doctor
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/foldlink-integration.XXXXXX")"
touch "$ROOT/.foldlink-test-root"
cleanup() {
  status=$?
  trap - EXIT
  "$(dirname "$0")/integration-cleanup.sh" "$ROOT" "$CLI" || exit 1
  exit "$status"
}
trap cleanup EXIT
mkdir "$ROOT/source" "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"
printf 'hello' > "$ROOT/source/original"
"$CLI" mount "$ROOT/source" "$ROOT/view-a"
[ "$(cat "$ROOT/view-a/original")" = hello ]
printf 'world' > "$ROOT/view-a/new file"
[ "$(cat "$ROOT/source/new file")" = world ]
mv "$ROOT/view-a/new file" "$ROOT/view-a/renamed"
ln -s original "$ROOT/view-a/symbolic"
[ "$(readlink "$ROOT/source/symbolic")" = original ]
ln "$ROOT/view-a/original" "$ROOT/view-a/hard"
chmod 600 "$ROOT/view-a/renamed"
touch -t 202501010101 "$ROOT/view-a/renamed"
xattr -w io.foldlink.test value "$ROOT/view-a/renamed"
[ "$(xattr -p io.foldlink.test "$ROOT/source/renamed")" = value ]
/usr/bin/perl -e 'open(my $f,"+<",$ARGV[0]) or die $!; rename($ARGV[0],$ARGV[1]) or die $!; unlink($ARGV[1]) or die $!; print $f "open-after-unlink" or die $!; close($f) or die $!' "$ROOT/view-a/renamed" "$ROOT/view-a/moved"
if [ "${FOLDLINK_MULTIVIEW:-0}" = 1 ]; then
  # Optional: FSKit 26 may reject another live mount of the same resource (EBUSY).
  "$CLI" mount "$ROOT/source" "$ROOT/view-b"
  "$CLI" unmount "$ROOT/view-b"
fi
"$CLI" unmount "$ROOT/view-a"
printf 'source-change' > "$ROOT/source/original"
"$CLI" mount "$ROOT/source" "$ROOT/view-b"
[ "$(cat "$ROOT/view-b/original")" = source-change ]
printf 'second-view' > "$ROOT/view-b/original"
[ "$(cat "$ROOT/source/original")" = second-view ]
printf 'directory-change' > "$ROOT/source/source-created"
[ -f "$ROOT/view-b/source-created" ]
"$CLI" unmount "$ROOT/view-b"
"$CLI" mount "$ROOT/source" "$ROOT/readonly" --read-only
if (printf bad > "$ROOT/readonly/original") 2>/dev/null; then echo 'Read-only write unexpectedly succeeded' >&2; exit 1; fi
if touch "$ROOT/readonly/forbidden" 2>/dev/null; then echo 'Read-only create unexpectedly succeeded' >&2; exit 1; fi
"$CLI" unmount "$ROOT/readonly"
echo 'Sequential filesystem integration checks passed. Run fidelity.sh to measure cache, metadata, events and locks.'
