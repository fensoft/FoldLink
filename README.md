# FoldLink

A bind mount alternative for macOS, powered by Apple's FSKit. Includes the native **FoldLink** app and a CLI. Present an existing directory at another directory without NFS or a third-party kernel extension.

FoldLink is distributed as source code only. No prebuilt binaries are provided; build and sign locally to use the filesystem extension.

**Status: experimental.** The signed app and extension have been tested with real mounts, including Finder folder creation, file writes, links, metadata, and read-only enforcement. A second simultaneous mount of the same source currently fails with “Resource busy” on the tested macOS version. This is a user-space filesystem; Linux kernel bind-mount semantics are not guaranteed.

## Screenshots

Configure the source folder, mount point, access mode, and optional mounting at login.

![FoldLink configuration editor showing example source and mount-point folders](docs/screenshots/configuration.png)

Inspect a mounted folder, reveal either path in Finder, or unmount it.

![FoldLink active-folder view showing source, target, access mode, and unmount controls](docs/screenshots/mounted-folder.png)

Screenshots use disposable demo folders on macOS 26.

## Requirements

- macOS 26.0 or later.
- Xcode 26 or later to build (Swift 6.2+, code uses Swift 5 language mode).
- A signed, installed FoldLink app and an enabled filesystem extension for actual mounts.
- To sign the FSKit extension yourself: paid Apple Developer Program membership. A free Personal Team cannot provision the FSKit Module capability. Users of a properly signed release do not need their own developer membership. See [Apple's capability matrix](https://developer.apple.com/help/account/reference/supported-capabilities-macos).

No third-party runtime dependencies. The GUI is a regular native SwiftUI app; the FSKit extension runs sandboxed. The CLI and GUI share validation and mounting code. There is no custom privileged daemon or implicit `sudo`.

## Build and run

```sh
make test
make build
open build/Build/Products/Debug/FoldLink.app
```

Open [FoldLink.xcodeproj](FoldLink.xcodeproj) in Xcode and select your development signing team for both the app and filesystem extension. For a compile-only build that does not require signing:

```sh
make build-unsigned
```

A compile-only build is **not** an installable release. For development, signing can also be supplied explicitly:

```sh
scripts/build.sh DEVELOPMENT_TEAM=YOUR_TEAM_ID
```

Use the same signing team for the app, CLI, and filesystem extension. For a checkout inside Dropbox or another cloud-synced folder, put build products outside that folder to avoid Finder metadata breaking code signing:

```sh
export FOLDLINK_BUILD_DIR="$HOME/Library/Developer/Xcode/DerivedData/FoldLink"
scripts/build.sh -allowProvisioningUpdates
```

The resulting app is at `$FOLDLINK_BUILD_DIR/Build/Products/Debug/FoldLink.app`. When testing that build directly, set `FOLDLINK_CLI` to its `Contents/MacOS/foldlink_bindmount` executable for the smoke and integration scripts.

After building with a suitable identity:

1. Copy `FoldLink.app` into `/Applications` and open it once.
2. Open **System Settings → General → Login Items & Extensions**, scroll to Extensions, select **By Category**, then open **File System Extensions** using its ⓘ button.
3. Enable **FoldLink Filesystem**.
4. Run `foldlink_bindmount doctor` using the bundled CLI path below.

Use **By Category** for this step. On affected macOS 26 versions, the **By Application** toggle can silently fail because the Settings component's enablement request is rejected by FSKit. This is a [reported macOS Settings issue](https://github.com/macfuse/macfuse/issues/1194); a valid extension signature alone does not resolve it.

The extension is bundled at `FoldLink.app/Contents/Extensions/FoldLinkFS.appex`. It is not a system extension installed through `systemextensionsctl`.

## CLI

The CLI ships with the app:

```sh
/Applications/FoldLink.app/Contents/MacOS/foldlink_bindmount --help
```

Optionally create a symlink in a directory you already use on `PATH`:

```sh
mkdir -p "$HOME/.local/bin"
ln -s /Applications/FoldLink.app/Contents/MacOS/foldlink_bindmount "$HOME/.local/bin/foldlink_bindmount"
```

The app's GUI executable is named `FoldLinkApp`, so it can coexist with `foldlink_bindmount` on case-insensitive macOS filesystems.

```sh
mkdir -p "$HOME/shared" "$HOME/project/shared"
foldlink_bindmount mount "$HOME/shared" "$HOME/project/shared"
foldlink_bindmount list
foldlink_bindmount unmount "$HOME/project/shared"

# Read-only view
foldlink_bindmount mount "$HOME/shared" "$HOME/project/shared" --read-only

# Scriptable output and setup checks
foldlink_bindmount list --json
foldlink_bindmount doctor --json
```

Both directories must exist. The target must be empty and unmounted. FoldLink rejects directory ancestry, aliases of the same directory, mounted descendants, and recursive relationships with existing mounts. Finder keeps the target folder's name. On the tested macOS version, FSKit rejects a second simultaneous mount of the same source with “Resource busy”; unmount the first view before mounting another. Prefix relative paths beginning with `-` with `./`, or use `--` before positional paths for `mount`.

Writes, deletes, and renames through a writable mount affect the source. Unmounting preserves the source and the empty target directory. Unmounting a busy volume fails; FoldLink never force-unmounts automatically or unmounts another filesystem type. Permissions and macOS privacy protections remain in effect. If a mount fails, inspect the system error and `doctor` output; the tool does not silently retry with root privileges.

Exit codes: `0` success, `1` operation/setup failure, `64` invalid command arguments. `doctor` returns `1` when setup is incomplete. `list --json` returns an array with `source`, `target`, `readOnly`, and `fileSystemType`. `doctor --json` returns `version`, `supportedOS`, `extensionInstalled`, `extensionEnabled`, `message`, and optional `extensionPath`. Paths are JSON strings, not shell-escaped strings.

## App

Choose source and target directories, select read-only access if needed, and click **Mount**. **Save Configuration** stores the named paths for later; mounting does not implicitly save. Mounted targets appear under **Active Mounts**, keep their configuration names, and their saved configurations are hidden until they are unmounted. Unmounting restores and selects the saved configuration. The active mount list also shows mounts created through the CLI. Select an active mount to reveal its directories or unmount it.

### Mount at login

Enable **Mount at login** and save the configuration. For an already mounted saved configuration, its toggle applies immediately. Existing configurations default to off. Disabling or removing the last enabled configuration unregisters background mounting without unmounting existing views.

The signed app uses a bundled macOS LaunchAgent to run its CLI at login; the GUI does not need to be open. It runs as the logged-in user, after login, rather than before anyone logs in. macOS may require approval under **System Settings → General → Login Items & Extensions → Allow in the Background**; the sidebar provides a link when setup is needed. Keep the signed app installed so the helper remains available.

Registering the background service may also mount opted-in configurations immediately. Saving a configuration with this option off does not itself mount it. You can manually run `foldlink_bindmount automount` to attempt the saved login configurations. The helper skips existing matching views, leaves occupied targets untouched, continues after individual failures, and makes three attempts over about 20 seconds to allow services and source volumes to become available. It then exits; missing sources that appear later require a manual mount or another `automount` invocation. Logs use subsystem `io.github.foldlink.app`, category `automount`.

If you replace the app's helper executable, disable all **Mount at login** options and re-enable the desired ones to refresh macOS's service registration. Revoking background permission in System Settings is respected.

Configurations are stored in `~/Library/Application Support/FoldLink/mounts.json`. The system mount table determines mounted state. Removing a configuration leaves its mount running. Unmount before editing an active configuration. Corrupt or unknown-version configuration files are never silently overwritten.

On first use, FoldLink moves a valid legacy `BindMount/mounts.json` configuration into this folder without changing its contents. An existing FoldLink configuration takes priority; invalid or unsupported legacy files are left untouched.

Mounts do not depend on the app window staying open. They are not restored automatically after logout or restart.

## Testing

```sh
make test
make build-unsigned
make smoke
```

Unit tests exercise path safety, CLI parsing, process output, configuration persistence, and direct FSKit operations on disposable backing directories. They do not prove the system's FSKit mount, cache, or file-event behavior.

After installing a signed app and enabling the extension, run real mount checks:

```sh
FOLDLINK_INTEGRATION=1 \
FOLDLINK_CLI=/Applications/FoldLink.app/Contents/MacOS/foldlink_bindmount \
scripts/integration.sh
```

The script uses its own temporary directory and normal unmounts. It tests content round trips, links, metadata, open-file rename/unlink, and sequential read-only mounts. Set `FOLDLINK_MULTIVIEW=1` to also attempt simultaneous views; FSKit rejected that attempt with “Resource busy” on the tested macOS 26.5.2 installation.

Measure filesystem fidelity separately:

```sh
FOLDLINK_INTEGRATION=1 \
FOLDLINK_CLI=/Applications/FoldLink.app/Contents/MacOS/foldlink_bindmount \
make fidelity
```

This compiles a native probe for resource forks, Finder metadata xattrs, copying, sparse files, preallocation, shared mmap, ACLs, locks, cached reads, vnode events, and normal remount recovery. `PASS` means that specific check worked. `LIMIT` records an observed platform or build limitation; the normal diagnostic run still exits successfully if its other checks and cleanup succeed. Add `FOLDLINK_REQUIRE_FIDELITY=1` to exit 2 when any limit is observed. Unexpected failures and cleanup failures exit 1. CI compiles this probe but cannot run mounted tests without an installed signed extension.

Run everyday workflow checks with the same environment variables and `make workflows`. They exercise Git init/add/commit/checkout/fsck, compilation and execution, editor atomic replacement and notifications, a 32 MiB copy, and a held-file normal-unmount failure. Independent probes continue after a Git or compiler failure, and the script exits nonzero if any workflow fails. Cleanup checks the entire disposable Git tree against known filenames and object-name patterns before deleting it; unknown files, symlinks or remaining mounts retain data.

The current signed development build passes Git object creation, branch checkout and fsck, plus compilation and execution through the mounted path. It preserves the writable creation descriptor when final permissions are read-only and declares Apple's executable-file sandbox entitlement. Mounted preallocation also passes. The macOS 26 fidelity limits described above still apply; these results do not establish complete source/view coherence or validate a public release candidate.

On macOS 26, direct source edits can leave the mounted view stale. Close users of the mount, unmount normally, then mount the same configuration again to recover current data. Do not rely on source/view locking or source-change notifications. See the [measured limits and safe workflow](docs/limitations.md) before using both paths concurrently. Tests use disposable fixtures only.

## Publishing

See [distribution notes](docs/distribution.md) before publishing binaries. The current bundle identifier prefix `io.github.foldlink.app` is a development placeholder: replace it with an identifier you control in the Xcode project and `FoldLinkInfo.extensionIdentifier` before public distribution. Original FoldLink code is licensed under the [MIT License](LICENSE). Apple's adapted sample code retains its separate permissive license in [Extension/LICENSE.txt](Extension/LICENSE.txt).

The repository includes macOS build and test CI. Signing secrets and notarization credentials are never part of the repository. No GitHub repository or release is created automatically.

`make release-unsigned` builds and packages both Apple silicon and Intel slices, producing an explicitly unsigned ZIP and SHA-256 checksum under `artifacts/`. The manual **Unsigned universal build** GitHub workflow produces the same files without secrets. These are build artifacts, not installable FSKit releases. A publisher can run `scripts/verify-release.sh /absolute/path/FoldLink.app` on a signed, stapled candidate; it rejects unsigned/ad-hoc builds and the development namespace. See [the release checklist](docs/release-checklist.md) for the remaining gates.

## License

Original FoldLink code is licensed under the [MIT License](LICENSE). Adapted Apple sample code retains its separate license; see [third-party notices](THIRD_PARTY_NOTICES.md).
