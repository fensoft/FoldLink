#!/bin/bash
# Read-only gate for a publisher's signed, stapled release. Never signs or uploads.
set -euo pipefail
[ "$#" = 1 ] || { echo "Usage: $0 /absolute/path/FoldLink.app" >&2; exit 64; }
APP="$1"
fail() { echo "Release check failed: $*" >&2; exit 1; }
read_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
[ -d "$APP" ] || fail 'App bundle is missing.'
EXT="$APP/Contents/Extensions/FoldLinkFS.appex"
AGENT="$APP/Contents/Library/LaunchAgents/io.github.foldlink.automount.plist"
for plist in "$APP/Contents/Info.plist" "$EXT/Contents/Info.plist" "$AGENT"; do plutil -lint "$plist" >/dev/null || fail 'Missing or invalid bundled property list.'; done
for executable in "$APP/Contents/MacOS/FoldLinkApp" "$APP/Contents/MacOS/foldlink_bindmount" "$EXT/Contents/MacOS/FoldLinkFS"; do
  [ -x "$executable" ] || fail "Missing executable: $executable"
  lipo "$executable" -verify_arch arm64 x86_64 || fail 'Release must include arm64 and x86_64.'
  for architecture in arm64 x86_64; do
    build_info=$(xcrun vtool -arch "$architecture" -show-build "$executable") || fail 'Cannot inspect Mach-O deployment metadata.'
    minimum=$(printf '%s\n' "$build_info" | awk '$1 == "minos" { print $2 }')
    platform=$(printf '%s\n' "$build_info" | awk '$1 == "platform" { print $2 }')
    [ "$platform" = MACOS ] || fail 'Executable slice must target macOS.'
    case "$minimum" in
      26.0|26.0.0) ;;
      *) fail "Mach-O minimum must be 26.0: $executable ($architecture: $minimum)" ;;
    esac
  done
done
for bundle in "$APP" "$EXT"; do
  [ "$(read_key "$bundle/Contents/Info.plist" LSMinimumSystemVersion)" = 26.0 ] || fail 'Expected macOS minimum 26.0.'
done
codesign --verify --deep --strict "$APP" || fail 'Developer ID signature verification failed.'
team=''
for executable in "$APP/Contents/MacOS/FoldLinkApp" "$APP/Contents/MacOS/foldlink_bindmount" "$EXT"; do
  signature=$(codesign -dv --verbose=4 "$executable" 2>&1) || fail 'Cannot inspect signature.'
  [[ "$signature" == *'Authority=Developer ID Application:'* ]] || fail 'Developer ID Application signature required; ad-hoc/development builds are not public releases.'
  [[ "$signature" == *'runtime)'* || "$signature" == *'runtime,'* ]] || fail 'Hardened runtime is required.'
  current_team=$(printf '%s\n' "$signature" | sed -n 's/^TeamIdentifier=//p')
  [ -n "$current_team" ] && [ "$current_team" != 'not set' ] || fail 'Missing team identifier.'
  if [ -n "$team" ]; then [ "$team" = "$current_team" ] || fail 'Executable signing teams differ.'; else team="$current_team"; fi
done
app_id=$(read_key "$APP/Contents/Info.plist" CFBundleIdentifier)
[ "$app_id" != io.github.foldlink.app ] || fail 'Replace the development namespace with publisher-owned identifiers.'
[ "$(read_key "$EXT/Contents/Info.plist" CFBundleIdentifier)" = "$app_id.filesystem" ] || fail 'Extension identifier must match the app namespace.'
[ "$(read_key "$AGENT" BundleProgram)" = Contents/MacOS/foldlink_bindmount ] || fail 'Background helper path is invalid.'
[ "$(read_key "$AGENT" ProgramArguments:1)" = automount ] || fail 'Background helper arguments are invalid.'
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/foldlink-release-check.XXXXXX")"
trap 'rm -f "$TEMP/extension.plist"; rmdir "$TEMP"' EXIT
codesign -d --entitlements :- "$EXT" > "$TEMP/extension.plist" 2>/dev/null || fail 'Cannot read extension entitlements.'
for entitlement in com.apple.security.app-sandbox com.apple.developer.fskit.fsmodule com.apple.security.files.user-selected.executable; do
  [ "$(read_key "$TEMP/extension.plist" "$entitlement")" = true ] || fail "Missing extension entitlement: $entitlement"
done
for key in com.apple.security.get-task-allow get-task-allow; do
  debug_entitlement=$(read_key "$TEMP/extension.plist" "$key" 2>/dev/null || true)
  [ "$debug_entitlement" != true ] || fail 'Debug task access must not be enabled in the release extension.'
done
[ -f "$EXT/Contents/embedded.provisionprofile" ] || fail 'Missing extension provisioning profile.'
# Stapling and Gatekeeper are independent checks; a valid signature is insufficient.
xcrun stapler validate "$APP" || fail 'Missing or invalid notarization ticket.'
spctl --assess --type execute --verbose=2 "$APP" || fail 'Gatekeeper assessment failed.'
echo 'Static signed-release checks passed. Signed mounted tests and clean-machine testing are still required.'
