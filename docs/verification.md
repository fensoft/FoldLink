# Local verification

Implementation checks were run on macOS 26.5.2 with Xcode 26.6 (Apple Swift 6.3.3) on Apple silicon.

- Shared package and direct filesystem tests include operation handlers on disposable backing directories, without mounting a volume. See the latest mounted follow-up below for the current result.
- Complete unsigned Xcode build: passing for the app, embedded CLI, and filesystem extension.
- CLI smoke checks: help, version, mount-list JSON, diagnostics JSON, and invalid-argument exit code.
- GUI executable launched successfully and remained running. Layout, interaction and accessibility still need manual verification.
- Shell syntax checks for the build, test, smoke, and integration scripts.
- Independent code review followed by regression fixes for directory pagination/verifiers, special-file enumeration, failed-creation descriptor lifetime, and integration cleanup. Case aliases and macOS Data-volume aliases are covered by path-validation regressions.

An attempted ad-hoc signed build failed with Xcode's message: “FoldLinkFS has entitlements that require signing with a development certificate.” No certificate or signing-team configuration was supplied. The extension is not installed/enabled according to the local `doctor` result.

The user subsequently activated their developer account and configured signing. Apple's [macOS capability matrix](https://developer.apple.com/help/account/reference/supported-capabilities-macos) confirms the FSKit Module capability is unavailable to the free Apple Developer tier. The supported signing path requires a paid developer membership, or distribution by a maintainer who has an appropriate identity.

## Signed installation follow-up

The app and CLI were aligned to the extension's provisioned development team. A signed development build succeeded, and the app was installed at `/Applications/FoldLink.app`. The installed app passes code-signature verification. FSKit discovers the installed extension, but reports it disabled; user enablement in System Settings is the remaining prerequisite for actual mount tests.

The initial signed build in the Dropbox checkout failed because the cloud provider added `com.apple.FinderInfo` metadata to the generated extension bundle. Building with `FOLDLINK_BUILD_DIR` set outside cloud storage resolved the failure. No source-folder metadata was removed.

The system logs during failed enablement attempts repeatedly reported `errno 2, retrieving team ID`. These match the [reported macOS Settings By Application enablement defect](https://github.com/macfuse/macfuse/issues/1194). Its maintainer-documented workaround is Extensions → **By Category** → File System Extensions, which uses Apple's dedicated FSKit enablement component. Enablement through that path has not yet been verified locally.

## Mounted permission and naming follow-up

Enablement through **By Category → File System Extensions** succeeded. Real mount tests reproduced the Finder permission failure as `EROFS`: the `FSPathURLResource.isWritable` flag was false even for a writable mount, while the security-scoped URL actually permits writes. FoldLink now derives read-only restrictions from activation options, with backing permissions and the sandbox continuing to enforce source access. Mount callback options were empty; activation received the requested `-o` arguments.

The updated package suite passes all 34 tests, including target naming, literal option encoding, and activation read-only enforcement. The signed build and CLI smoke checks pass. An independent review found no actionable issues in the permission and naming changes.

The signed installed build passed these disposable-fixture checks:

- Finder created and renamed a folder through the mount; the result appeared in the source.
- File reads and writes, rename, symbolic and hard links, mode/time changes, xattrs, and open-file rename/unlink succeeded.
- A target named `目标, ro` retained that exact volume name, without interpreting the comma or text as options. The user's target named `1` also reports volume name `1` in Finder.
- A sequential read-only mount allowed reads and rejected creation. The system volume read-only flag remained false; enforcement came from the extension.

The full integration script did **not** pass: FSKit rejected a second simultaneous mount of the same source with `Resource busy`. Cleanup normally unmounted the first view. Source-to-view and view-to-view coherence, file-event delivery, busy unmount behavior, general UI accessibility, and signed public distribution remain unverified. The project remains experimental.

## Login mounting and display follow-up (2026-12-02)

- All 44 package tests pass, including old configuration decoding, startup preference persistence, opt-in filtering, already-mounted and occupied targets, failure isolation, mount-table failure handling, and configuration association by both source and target.
- The signed app build embeds the LaunchAgent in `Contents/Library/LaunchAgents`; its property list and the complete app signature validate.
- Actual installed-app SMAppService registration succeeded with status `enabled`. With the GUI quit, macOS launched the embedded CLI, mounted an opted-in disposable source, and the mounted file was readable. The job exited with status zero. This exercises the same helper path used at login; a complete logout/login cycle was not performed.
- The disposable view was normally unmounted, the test configuration was removed, the original configurations were verified semantically unchanged, and the temporary service registration was unregistered with status `notRegistered`. Existing configurations remain opted out.
- The installed CLI reports the live source as a normal filesystem path. Accessibility inspection confirmed the configured active heading and the decoded source path in the GUI.
- Independent review identified a target-only association problem when saved configurations share a target. Matching source and target fixes the name, preference toggle, filtering and unmount selection; the reviewer confirmed the fix.

## macOS 26 fidelity follow-up (2026-12-02)

The macOS deployment target remains **26.0**. No macOS 27 APIs or private APIs were added. The project has no hardcoded development team, and this work did not sign or install a replacement extension.

- All **47** package tests pass. New coverage checks preallocation byte counts, unchanged contents and logical size, ignored offsets for `fromEOF`, persistent allocation after closing, contiguous/all/persist flags, read-only rejection, invalid lengths/flags, unsupported offset mode, and cleanup retention of unknown files.
- The app, embedded CLI and extension build with `CODE_SIGNING_ALLOWED=NO`. CLI smoke checks pass. The native mounted probe compiles with `-Wall -Wextra -Werror` and a macOS 26.0 minimum; shell syntax checks pass.
- Sequential mounted integration passes using the previously installed signed development build, including read-only writes and creates being rejected. The revised sequence no longer stops at a second simultaneous source mount before reaching read-only coverage. Simultaneous mounting remains an explicit opt-in check.
- The permanent mounted fidelity probe passes basic resource-fork xattrs and named-fork reads, FinderInfo/tag bytes reaching the source, data copying, sparse-hole reads and backing allocation, shared mmap/msync writeback, same-view `flock` and byte-range lock exclusion, and view-write `NOTE_WRITE`. Source edits produced no view `NOTE_WRITE` over a monotonic one-second observation window. Normal unmount/remount exposed the final direct source edit.
- The probe reports **eight limits** on that older installed build: xattr copying, source/view `flock`, source/view POSIX byte-range locks, missing preallocation operation, ACL visibility, ACL updates, warmed external reads, and external edit notifications. Metadata copying returned `EINVAL` and also reported `EPERM` for `com.apple.quarantine`; its root cause is not established. Default diagnostic mode exits zero after reporting limits; strict mode was verified to exit **2**, after successful cleanup.
- New preallocation forwarding is verified directly and by compilation, **not through a newly installed mounted extension**. Testing that boundary still requires a suitably signed build. Existing signed-app measurements must not be presented as validation of the new operation.
- Every test used marked disposable directories and normal unmounts. No test mounts remain. Independent review identified an event-wait race; the probe now aggregates events until the observation deadline, with a source event unable to end the view observation prematurely.

See [the measured limits](limitations.md) for the supported workflow and the scope of each check. These results do not establish complete ACL, metadata, mmap, event or cross-path coherence.

## Release-readiness follow-up (2026-12-02)

- **52 direct tests pass.** A new regression first reproduced Git's failed write to a file created with mode `0444`. Transferring the writable creation descriptor into the item makes the test pass, preserves the final mode and content, and denies a new writable open after close. Existing creation-failure descriptor-leak tests still pass. Cleanup tests now cover a known disposable Git tree, unknown entries and symlinks pointing outside it.
- **Universal unsigned Release build and packaging pass.** Host, CLI and extension contain arm64 and x86_64 slices targeting macOS 26.0. The unsigned ZIP and SHA-256 file are in ignored `artifacts/`; checksum verification and the Release CLI smoke suite pass. No personal identity was used, and no replacement extension was installed.
- The new read-only signed-release checker rejects that unsigned app with the expected Developer ID signature failure. A real Mach-O regression, observed failing before the checker fix, mutates each universal CLI slice to require macOS 27 despite a 26.0 plist; both cases are now rejected at the deployment check. A successful Developer ID/notarization gate run remains unverified without a publisher-signed candidate.
- The expanded fidelity probe isolates the metadata-copy failure: copying data/FinderInfo/tags without a fork succeeds, source-to-source and source-to-view copies with a fork succeed, while a nonzero resource-fork EOF xattr read returns `EINVAL` through the mounted path. The equivalent source read returns zero. Apple's `copyfile_rsrc` loop makes that read; the separate quarantine warning is not the established copy failure point. FSKit 26's whole-value xattr callback exposes no position to repair. Strict mode reports **nine limits** on the older installed build and exits **2** after normal cleanup and successful remount recovery.
- The new real-workflow harness returns **1** on the installed older build, correctly reporting the known Git object-creation failure and immediate compiler-output execution failure. Independent probes continue: editor atomic replacement, old-descriptor reads, file/directory vnode notifications, a 32 MiB exact copy, and held-file busy-unmount protection all pass. Normal unmount succeeds after holders close. These passes do not establish source/view coherence.
- A freshly compiled disposable binary had quarantine metadata attributed to FoldLinkFS. Removing quarantine from **only that generated diagnostic file** allowed execution via both source and view. Production code never strips quarantine. The extension now declares Apple's documented executable-file sandbox entitlement; this configuration change needs a newly signed mount test before claiming the compiler workflow is fixed.
- Both native probes compile for macOS 26 with warnings treated as errors. Shell, Ruby, entitlement-plist and workflow-YAML syntax checks pass. The manual unsigned GitHub workflow packages build artifacts and verifies release-gate refusal; it does not sign, enable extensions or publish a release.
- Independent review identified inherited Git environment routing and incomplete deployment-floor checks. The workflow clears routing/injected configuration variables and ignores personal Git configuration; the release gate now checks every architecture's Mach-O minimum. The reviewer confirmed those fixes and identified the macOS debug-entitlement key spelling, which was corrected to reject both spellings.
- All disposable diagnostic/workflow mounts were normally removed, including retained busy fixtures after their holders exited. No test mounts remain.

Remaining external gates: confirm the project license and GitHub publisher/repository; update publisher-owned identifiers consistently; obtain a candidate signed by an authorized publisher; validate new preallocation, Git creation behavior and executable output through that exact signed extension; then notarize and test the download on a clean account/Mac. See [the concrete checklist and release-note draft](release-checklist.md). No commit, push or GitHub publication has been performed.

## Signed local reinstall (2026-12-02)

The user explicitly authorized their existing Apple Development certificate for **this local installation only**. A new Debug build was signed outside cloud storage, verified, and installed in `/Applications/FoldLink.app`, replacing the older bundle. The app was reopened; its filesystem extension remains installed and enabled. The installed extension executable matches the newly built one, and saved configuration bytes are unchanged. No development team was written into the project or provisioning/signing credentials added to Git.

- Sequential mounted integration exits **0**, including read-only enforcement.
- The complete mounted workflow harness now exits **0**: Git init, add, commit, branch checkout, status and fsck; compile, link and execute through the mount; editor replacement, old-descriptor reads and vnode notifications; a 32 MiB exact copy; and a busy normal-unmount refusal followed by successful unmount after closing.
- Mounted `F_PREALLOCATE` forwarding now passes. The new executable-file entitlement is present in the signed extension; compiler execution passes without stripping quarantine from the workflow fixture.
- Strict fidelity exits **2** with **eight measured limitations**; resource-fork offsets/copying, source/view locks, ACLs, warmed external reads and external notifications remain limited. Normal remount recovery passes.
- All disposable mounts are normally removed. The installed app remains running, and existing source/configuration files were preserved.

This verifies the new operations on the local Apple Development build. It does not establish Developer ID signing, notarization, a clean-machine download experience, or permission to distribute using the user's identity.

## FoldLink application rename (2026-12-02)

The app product is now `FoldLink.app`, with FoldLink visible in its window, menus, alerts, diagnostics and filesystem-extension display name. The Xcode scheme, build/release scripts, CI artifact paths, documentation and screenshots use the new app name. The internal GUI executable remains `FoldLinkApp`, and the CLI remains `foldlink`. Bundle identifiers, the filesystem type, the login helper identifier and configuration storage remain compatible.

The locally signed build replaces the old installation at `/Applications/FoldLink.app`; `/Applications/FoldLink.app` no longer exists. The installed app directory's identity was preserved during the rename/update. Saved configuration bytes are unchanged, and the GUI still reports mounting at login enabled. An initial real-mount attempt returned ExtensionKit error 2 despite enabled diagnostics; removing the duplicate build-extension registration and refreshing the installed registration resolved it. A subsequent disposable mount, complete sequential integration and CLI smoke checks pass. No test mounts remain.

All 52 direct tests pass. The renamed universal unsigned Release package and checksum are generated as `FoldLink-0.1.0-unsigned.zip` and its `.sha256` file. The signed installation remains authorized for local use only.

## Complete FoldLink naming follow-up

The project, Swift modules and symbols, filesystem type (`foldlink`), bundle identifiers, logging subsystem, extension, and login-agent label now use FoldLink naming. The CLI is `foldlink_bindmount`. Saved configuration defaults to `~/Library/Application Support/FoldLink/mounts.json`; a validated legacy file is moved without re-encoding, and an existing new configuration takes priority.

- All 55 package tests pass, including legacy migration, destination precedence, and invalid/future-schema preservation.
- The signed local development app builds, installs, and launches; code-signature verification passes. The renamed extension is installed and enabled.
- Real sequential mount/unmount integration and CLI smoke checks pass against the installed CLI.
- The local saved configuration matches its pre-migration backup byte for byte. The empty legacy configuration folder was removed.
- The old background service is unregistered. The new service is enabled under `io.github.foldlink.automount` and invokes `Contents/MacOS/foldlink_bindmount`.
- The universal unsigned Release package builds and its SHA-256 validates. No public signing identity or development team was added to the project.
