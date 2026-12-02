#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
CLI="${FOLDLINK_CLI:-$PWD/build/Build/Products/Debug/FoldLink.app/Contents/MacOS/foldlink_bindmount}"
"$CLI" --help
"$CLI" --version
"$CLI" list --json | /usr/bin/ruby --disable-gems -rjson -e 'JSON.parse(STDIN.read)'
set +e
"$CLI" doctor --json > .build/doctor.json
status=$?
set -e
[ "$status" = 0 ] || [ "$status" = 1 ]
/usr/bin/ruby --disable-gems -rjson -e 'JSON.parse(File.read(ARGV[0]))' .build/doctor.json
set +e
"$CLI" mount > .build/invalid-command.out 2>&1
status=$?
set -e
[ "$status" = 64 ]
echo 'CLI smoke checks passed.'
