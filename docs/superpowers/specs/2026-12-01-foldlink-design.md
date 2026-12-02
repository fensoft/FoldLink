# FoldLink design

Status: approved by user on 2026-12-01; implemented; signed mount verification pending.

## Intent

Build a general-purpose, publicly publishable macOS equivalent of a directory bind mount using FSKit. Provide both a command-line tool and a native graphical app. The existing NFS experiment in `poc/bind.sh` is context only; the new tool must accept arbitrary user-selected directories without repository-specific behavior.

The user selected a general tool and requested a CLI, a UI, and a project suitable for publishing on GitHub. All other choices below are proposed engineering defaults.

## Approaches

1. **Native SwiftUI app, CLI, shared Swift library, and FSKit extension — recommended.** Use macOS mount tools to activate the extension. This directly supports arbitrary source and target paths, keeps both interfaces consistent, and needs no custom privileged daemon.
2. **Privileged daemon with clients.** Offers a place for unattended or multi-user management, but introduces installation, authentication, and privilege boundaries that are unnecessary for the initial single-user tool.
3. **Sandboxed App Store host.** Potentially attractive for distribution, but the installed macOS 26 SDK exposes extension discovery through `FSClient`, not a public mount method. Supporting an App Store host would need separate feasibility work. GitHub distribution is the initial target.

Proceed with approach 1 if approved: an unsandboxed host and CLI with a sandboxed FSKit extension. Do not silently add privilege escalation when a system command fails. Capture and explain the actual error.

## Platform and packaging

- macOS 26.0 or later, because directory resources use `FSPathURLResource`.
- Swift, SwiftUI, and Apple's FSKit framework. Use the installed Xcode 26 toolchain; avoid third-party runtime dependencies.
- A checked-in Xcode project builds the host app, embedded FSKit extension, and bundled CLI. A Swift package contains shared logic and independently runnable tests where practical.
- Ship the CLI inside the app bundle, and document invoking it directly or creating a user-managed symlink on `PATH`. Installation of the app remains necessary for extension registration.
- Explain enabling the extension in System Settings before first use. Both interfaces report missing or disabled extensions and provide actionable setup guidance.
- Document local development signing and public Developer ID signing/notarization separately. Public release credentials, a signing team, a final publisher-owned bundle identifier, and notarization are publisher responsibilities. A successful unsigned build is not proof of an installable public release.
- Include README, architecture/limitations notes, contribution guidance, a license decision placeholder, and macOS CI for build and unit tests. Do not choose a license or fabricate publisher identity on the user's behalf; the license must be selected before public release.
- Prepare the repository locally. Creating a GitHub repository, publishing, or uploading releases is outside the present request.

## Filesystem contract

Each mount presents an existing source directory at a distinct, existing, empty target directory. Mutations through the target affect the source; unmounting removes the view without deleting the source or target. Allow one source to be mounted at several unrelated targets.

This is a user-space passthrough filesystem, not the kernel's Linux bind-mount facility. Do not promise identical file identity across views, cross-volume rename/hard-link behavior, performance, file-event delivery, or immediate cache coherence after modifications made outside a mount.

Initial operation scope:

- Lookup, directory enumeration, attributes, and filesystem statistics.
- Reading, writing, creating, truncating, renaming, deleting, and synchronizing files.
- Creating and removing directories; reading and creating symbolic links; hard links within a mounted volume where supported by the backing filesystem.
- Basic timestamps, ownership, permissions, and extended attributes, with precise POSIX errors where FSKit or the backing filesystem cannot support an operation.
- Read-only mounts enforced in the extension as well as requested through mount options.

Keep file descriptors as item identity where possible so rename and unlink of open files behave sensibly. Forward operations relative to directory descriptors rather than concatenating untrusted paths. Preserve raw filenames supported by FSKit. Negotiate case sensitivity and supported capabilities from the backing volume rather than declaring APFS defaults universally.

Do not silently remove AppleDouble files, hide arbitrary filenames, replace symlinks, clear targets, alter `/etc/exports`, or touch existing mounts. Unsupported operations must fail honestly rather than report success.

## Shared mounting layer

The app and CLI use one library for validation, extension discovery, system mount enumeration, invoking mount/unmount, and configuration persistence.

- Mount using `/sbin/mount -F -t foldlink` with arguments passed directly to `Process`, never through a shell. Confirm exact option behavior during implementation against the installed system and extension.
- Unmount normally through the system unmount tool. Report busy mounts; do not force-unmount automatically.
- Enumerate mounts using `getfsstat`/`statfs`, with the filesystem type and canonical target identifying FoldLink volumes. Do not parse human-readable `mount` output.
- The kernel mount table is authoritative for mounted state. Saved records are labels and configuration, not proof of an active mount. Do not offer to unmount a foreign filesystem occupying a saved target.
- Retain stdout, stderr, and exit status; distinguish path validation, permissions, extension setup, unsupported platform, and busy errors.
- Revalidate immediately before launching a mount operation. Treat the system operation as authoritative if paths change concurrently. No guarantee against malicious concurrent directory replacement is made by preflight validation alone.

Path checks reject nonexistent/non-directory paths, nonempty targets, identical source and target, already mounted targets, and source/target ancestry that creates recursion. Resolve symlink aliases for comparison. Check new configurations against existing FoldLink relationships to reject cycles between mounts. Never create or empty a target implicitly.

## CLI

```text
foldlink_bindmount mount SOURCE TARGET [--read-only]
foldlink_bindmount unmount TARGET
foldlink_bindmount list [--json]
foldlink_bindmount doctor [--json]
foldlink_bindmount --help
foldlink_bindmount --version
```

CLI commands are usable without opening the UI, after app installation and extension enablement. `mount` and `unmount` are foreground operations with meaningful exit codes and errors on stderr. `list` describes active FoldLink mounts. `doctor` checks platform support, installed extension identity/enablement, and setup prerequisites without changing the machine. JSON output has a documented schema suitable for scripts.

Direct CLI mounts do not implicitly become saved UI favorites. They do appear in the UI's active mount list. No automatic remount at login in this version.

## UI

A conventional native window, with a mount list and a details pane:

```text
FoldLink                              [+ Add Mount]
----------------------------------------------------
Shared sources        Source: /Users/me/shared
  Shared code         Target: /Users/me/project/shared
  Assets              [Choose Source] [Choose Target]
                      [ ] Read only
Active mounts         Status: Mounted
  /project/shared     [Reveal Source] [Reveal Target]
                      [Unmount]
----------------------------------------------------
Extension: Enabled                    [Refresh]
```

- Source and target selection use native directory pickers.
- Save named mount configurations in the user's Application Support directory using atomic writes and a versioned schema. Active CLI mounts are shown even without saved configurations.
- Keep mounted state separate from saved configuration. Removing a favorite does not unmount it. Editing an active configuration requires unmounting it first.
- Run mount operations asynchronously, disable conflicting actions while pending, and display errors with the affected paths and useful recovery steps.
- Refresh on activation, after operations, and periodically while the window is visible so CLI changes appear. Preserve selection during refresh.
- Provide onboarding instructions and an action to open System Settings for extension enablement, with a fallback if a settings deep link is unavailable.
- Use standard controls, keyboard navigation, accessibility labels, and light/dark mode. A menu-bar app, automatic mounting, launch agent, and global hotkeys are deferred.

## Extension and permissions

Use `FSUnaryFileSystem` and `FSPathURLResource`, with one volume per loaded resource and `FSVolume` operation protocols for the passthrough behavior. Configure the filesystem short name and path-resource support in the extension property list, with the FSKit entitlement and sandbox settings.

Follow the official resource lifecycle: obtain access to the supplied resource, retain it while loaded, and release security-scoped access and descriptors on unload or failure. Verify security-scope delivery through the system mount route in a real signed installation. UI directory selection alone must not be assumed to grant the separately hosted extension access.

FSKit and POSIX access checks remain in force. Do not implement ownership remapping, permission bypass, unrestricted helpers, or automatic Full Disk Access requests. Document system privacy restrictions if protected directories require additional user action.

## Verification and release criteria

1. Unit tests for path validation, relationship cycle detection, process argument construction/error mapping, JSON output, and saved-configuration behavior. Include spaces, Unicode, symlink aliases, similarly prefixed sibling paths, and corrupt configuration data.
2. Compile the app, CLI, and extension, and run shared unit tests on macOS CI. Signing and activation tests require a suitable real Mac and are separate from CI compile success.
3. An opt-in integration script creates disposable source and target directories, runs actual mounts, and verifies content round trips, rename, delete, symlinks, in-volume hard links, truncation, permissions, timestamps, extended attributes, read-only failures, and normal/busy unmount behavior. Cleanup unmounts only test mounts and removes only script-owned temporary directories.
4. Test open-file rename/unlink behavior and mutations made directly in the source and through two mounted views. Check repeated reads, attributes, directory enumeration, and file events. Report actual observed coherence limits. Do not call the filesystem bind-mount-equivalent for simultaneous writers unless these cases pass.
5. Manual UI checks cover first-run setup, invalid targets, saved configurations, external CLI mount/unmount, read-only selection, busy errors, and accessibility.
6. Document unsupported features and measured limitations. Release readiness requires installation and mount testing with signing and an enabled extension, not just compilation.

## Deferred work

Automatic login mounts; configuration sync; administrative multi-user mounts; arbitrary mount options; force unmount; network transport; Linux support; App Store distribution; benchmark claims; full ACL/file-event fidelity unless demonstrated by integration tests.

## Builder discretion

Choose module/type names, file layout, test framework, UI spacing, internal serialization, and CI details. Reuse Apple's official passthrough example only in accordance with its included license and preserve notices for any reused code. Do not add a dependency merely to parse this small CLI.

If the signed integration spike reveals an FSKit restriction preventing arbitrary target paths, multiple views of a source, or required resource access, report it before substituting a daemon, requiring root by default, or weakening the advertised behavior.

## Evidence

- [Apple: Building a passthrough file system](https://developer.apple.com/documentation/FSKit/building-a-passthrough-file-system) establishes the extension layout, path-resource lifecycle, and passthrough operation model.
- [Apple: FSKit](https://developer.apple.com/documentation/fskit/) describes user-space app extensions and `FSUnaryFileSystem`.
- [Apple: FSPathURLResource](https://developer.apple.com/documentation/fskit/fspathurlresource) documents transport of security-scoped URLs.
- The installed Xcode 26.6 SDK marks `FSPathURLResource` as available in macOS 26.0 and exposes only extension discovery in `FSClient`.
- The installed `mount(8)` manual documents `-F` for selecting an FSKit module.
