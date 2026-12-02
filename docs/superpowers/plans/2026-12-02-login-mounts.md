# Login mounts implementation plan

> **For agentic workers:** Use executing-plans to implement this inline, with one final review.

**Goal:** Add per-configuration opt-in background mounting at user login, while retaining mounted configuration names and displaying normal source paths.

**Architecture:** Persist `mountAtLogin` with a backward-compatible false default. An SMAppService LaunchAgent embedded in the signed app invokes the existing CLI's `automount` command; the GUI is not launched. Saved preferences control registration. macOS approval is surfaced in the UI. The helper retries failures briefly at login, skips matching mounts, never replaces occupied targets, and attempts other configurations after a failure.

**Tech stack:** Swift, SwiftUI, ServiceManagement, launchd, FSKit.

**Spec:** User requests in this session: keep the configured name after mounting; replace file URLs with local source paths; add optional automatic startup mounting without opening the app. Startup means login to the owning macOS account, not privileged pre-login mounting.

## Constraints and review focus

- Preserve existing configurations and default their new preference to false.
- Register only after the user saves or toggles an enabled preference; respect approval/revocation.
- Never overwrite a foreign or differently sourced mount. Continue after per-mount failures.
- Keep helper launches bounded and noninteractive; no forced unmount or persistent retry loop.
- Keep folder names and file URL escapes literal, and preserve the original target name in Finder.

## Tasks

- [x] Normalize FoldLink file-URL sources at the system mount boundary; regression-test escaped paths. Reuse configured names for active sidebar/detail labels.
- [x] Add backward-compatible saved startup preference and CLI parsing. Test old JSON, round trips, and invalid arguments.
- [x] Implement startup mounting orchestration with tests for opt-in filtering, existing/occupied targets, duplicate targets, and failure isolation. Add CLI execution and bounded retries with unified logging.
- [x] Embed a LaunchAgent using BundleProgram and RunAtLoad. Connect preference saves/removals to SMAppService registration and expose approval status plus a Settings link. Keep a toggle available for mounted saved configurations.
- [x] Update documentation, run full tests, build/sign, inspect embedded helper, review, install without duplicate app registrations, and verify source paths using the installed CLI. Leave users' existing opt-ins unchanged.

## Execution ledger

- Source URL regression reproduced before normalization: percent-encoded file URLs were returned verbatim. Name UI previously displayed a generic heading and target basename.
- Ruling: use Apple's bundled SMAppService agent rather than writing into ~/Library/LaunchAgents, so registration, approval and app relocation are managed by macOS.
- Ruling: enabling may run the LaunchAgent immediately as well as at future logins; show that behavior in the toggle explanation.
- Verification: 44 tests and signed build pass. Actual registered helper mounted a disposable source with the GUI closed and exited zero; registration and fixtures were cleaned up, preserving existing preferences. Full logout/login is untested.
- Review correction: associate active mounts with configurations by canonical source and target, rather than target alone. Added regression and obtained reviewer confirmation.
