#!/bin/bash
# Internal cleanup for script-owned integration fixtures. Never recursively deletes.
set -euo pipefail
ROOT="$1"
CLI="$2"
[ -f "$ROOT/.foldlink-test-root" ] && [ ! -L "$ROOT" ] || { echo "Refusing cleanup of unmarked test root: $ROOT" >&2; exit 1; }
query() {
  "$CLI" list --json > "$ROOT/.cleanup-mounts.json" || { echo 'Mount query failed; test data retained.' >&2; return 2; }
}
contains_mount() {
  /usr/bin/ruby --disable-gems -rjson -e '
    begin
      records = JSON.parse(File.read(ARGV[0]))
      root = File.realpath(ARGV[1])
      mode = ARGV[2]
      target = ARGV[3] && File.realpath(ARGV[3])
      raise "Invalid mount list" unless records.is_a?(Array)
      found = records.any? do |record|
        raise "Invalid mount record" unless record.is_a?(Hash) && record["target"].is_a?(String)
        path = File.realpath(record["target"])
        mode == "exact" ? path == target : (path == root || path.start_with?(root + "/"))
      end
      exit(found ? 0 : 1)
    rescue => e
      warn e.message
      exit 2
    end
  ' "$ROOT/.cleanup-mounts.json" "$ROOT" "$@"
}
query
for target in "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"; do
  [ -d "$target" ] && [ ! -L "$target" ] || { echo "Unexpected test directory: $target" >&2; exit 1; }
  if contains_mount exact "$target"; then
    "$CLI" unmount "$target" || { echo "Mount is busy; retained test data at $ROOT" >&2; exit 1; }
  else
    status=$?
    [ "$status" = 1 ] || exit 1
  fi
done
query
if contains_mount subtree; then
  echo "A mount remains under $ROOT; retained test data." >&2
  exit 1
else
  status=$?
  [ "$status" = 1 ] || exit 1
fi
# Device checks also protect against a foreign filesystem occupying a known directory.
for directory in "$ROOT/source" "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"; do
  [ -d "$directory" ] && [ ! -L "$directory" ] && [ "$(stat -f %d "$directory")" = "$(stat -f %d "$ROOT")" ] || { echo 'Unexpected directory or filesystem; retained test data.' >&2; exit 1; }
done
# Only these filenames were created by the integration script. Unknown files keep the root nonempty.
/usr/bin/ruby --disable-gems "$(dirname "$0")/workflow-cleanup.rb" "$ROOT/source/workflow-repo"
for name in original 'new file' renamed moved symbolic hard source-created forbidden fidelity-file fidelity-cache fidelity-copy fidelity-control fidelity-sparse fidelity-preallocate workflow-editor workflow-save workflow-code.c workflow-program workflow-large workflow-copy; do
  rm -f "$ROOT/source/$name"
done
rmdir "$ROOT/source" "$ROOT/view-a" "$ROOT/view-b" "$ROOT/readonly"
rm -f "$ROOT/.cleanup-mounts.json" "$ROOT/.foldlink-test-root"
rmdir "$ROOT"
