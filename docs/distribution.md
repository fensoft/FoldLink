# Distribution

FoldLink is currently distributed as source code only at [fensoft/FoldLink](https://github.com/fensoft/FoldLink). No prebuilt binaries are published. The binary-release instructions below are reference material for a future publisher.

The repository builds locally without publishing or modifying system configuration. `make build-unsigned` is intended for compile verification. Unsigned or ad-hoc artifacts do not establish that macOS will activate the FSKit extension on another machine.

**Signing prerequisite:** Apple's [macOS capability matrix](https://developer.apple.com/help/account/reference/supported-capabilities-macos) lists FSKit Module for Apple Developer Program and Developer ID signing, but not the free Apple Developer tier. A free Personal Team is insufficient. Individual paid enrollment is enough; an organization is not required. People installing a properly signed release do not need their own signing membership. Without a suitable signing identity, this project can be compiled and its direct protocol tests run, but its FSKit mount functionality cannot be validated through the supported installation route.

Before a public release:

1. Original FoldLink code uses the [MIT License](../LICENSE). Retain the Apple sample license and notices.
2. Replace the placeholder app and extension bundle identifiers with publisher-owned identifiers in both Xcode configurations. Update `FoldLinkInfo.extensionIdentifier` in the shared core to match the extension. Also update logging subsystem strings, the LaunchAgent label and filename, the Xcode reference to that filename, and `MountModel`'s `SMAppService.agent(plistName:)` call together. The release checker currently expects the bundled agent filename `io.github.foldlink.automount.plist`; update it there too when choosing the publisher namespace.
3. Select a development team. Use appropriate Developer ID signing for distribution, with the FSKit entitlement on the sandboxed extension and hardened runtime on executable targets. Do not enable the host sandbox without reworking and testing the mounting route.
4. Run the signed app, sequential integration, fidelity and workflow checks on a real Mac. Specifically verify the new preallocation operation, Git read-only-mode object creation and executable-file entitlement. Keep the extension sandboxed and preserve existing source quarantine metadata; do not strip source xattrs as a workaround. A signing or entitlement error is a failed release check, even if unit tests pass.
5. Archive a universal build using Xcode's Archive action or the equivalent `xcodebuild archive` command with your signing configuration. Inspect that the app contains the CLI and the ExtensionKit extension.
6. Export and notarize the app with your publisher credentials using Apple's current distribution workflow. Staple and validate the notarization ticket, then test the downloaded archive on a separate Mac/user account. No signing passwords or API keys belong in this repository.
7. Run `scripts/verify-release.sh /absolute/path/FoldLink.app` and complete the [release checklist](release-checklist.md), explicitly disclosing accepted macOS 26 limits. Document that users must install the app and enable its filesystem extension before using the CLI. Keep an experimental label until the advertised workflows pass on the signed candidate.

The shared Xcode scheme builds all three targets. Debug builds default to the active architecture; Release builds support the toolchain's standard macOS architectures. Public CI intentionally does not sign, enable extensions, mount volumes, or publish releases.

The native GUI executable is `FoldLinkApp` and the command-line executable is `foldlink_bindmount`; preserve those distinct names on case-insensitive filesystems. The CLI can be invoked inside the app bundle or through a symlink. An unaccompanied CLI does not install/register the extension.

## Builds without a publisher certificate

`make release-unsigned` uses Release settings, explicit `arm64 x86_64` architectures, `ONLY_ACTIVE_ARCH=NO`, and disabled signing. It writes an unsigned app ZIP and SHA-256 checksum to ignored `artifacts/`. The manual GitHub workflow uploads these as compile artifacts; it neither creates a GitHub Release nor signs anything. This needs no secrets and does not use a local signing identity.

The release checker is read-only. It checks bundle components, both architecture slices, the macOS 26.0 minimum, signature validity, Developer ID authority, common signing team, hardened runtime, extension identifier relationship, helper arguments, required extension entitlements/profile, stapling and Gatekeeper assessment. It rejects the development namespace. Static checks do not prove FSKit activation, source correctness, license ownership or clean-machine behavior. Its unsigned rejection is exercised locally and in the manual workflow; a successful signed run remains a publisher prerequisite.

The repository does not contain a signing identity or hardcoded development team. The user subsequently authorized their existing Apple Development certificate for a **local installation only**; that installed build passes the mounted preallocation and everyday workflow checks. This does not authorize distribution using that identity and is not a Developer ID/notarized release. An authorized publisher must still provide publisher-owned identifiers and signing/notarization setup, and repeat validation on the exact public candidate. Apple's [Developer ID distribution guide](https://help.apple.com/xcode/mac/current/en.lproj/dev31de635e5.html) and [provisioning-profile explanation](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles) describe the supported route.
