# macOS 26 release readiness implementation plan

> **For agentic workers:** Execute inline with executing-plans, then request one independent review.

**Goal:** Carry out the four release-readiness steps approved by the user's “do all”: signed-path validation where authorized, metadata-copy diagnosis, real workflow tests and GitHub source-release preparation.

**Architecture:** Keep the existing macOS 26 FSKit design and unsigned default builds. Diagnose metadata copying at the caller/library/extension boundaries before changing production handlers. Add opt-in disposable workflow probes and safe cleanup. Prepare a source release and an explicit signed-binary release gate; do not imply an unsigned archive is installable.

**Tech stack:** Swift, FSKit 26, Darwin C, shell, Xcode, GitHub Actions.

**Spec:** The four recommendations in the preceding conversation were explicitly approved. Preserve the earlier prohibition on using the user's own signing identity. License and publisher-owned namespace await the requested user details.

## Constraints and review focus

- macOS deployment floor 26.0; public APIs only; no personal signing, extension replacement, publishing, or credentials in the repository.
- Preserve existing staged changes and source data. Use disposable fixtures, normal unmounts and fail-closed exact-file cleanup.
- Distinguish probe defects, sandbox policy and extension bugs. Never report a library callback failure as an established driver defect without isolating it.
- Cover Git object/index workflows, atomic-save editors, compiler input/output, file watching, large-file copying and held-descriptor unmount behavior.
- A signed-binary release gate must reject unsigned/ad-hoc apps, mismatched identifiers, missing CLI/agent/extension, wrong architectures or deployment floor, and missing FSKit entitlement. It must not sign automatically.
- Do not invent a GitHub publisher identity or silently apply a license while the clarification is pending.

## Tasks

- [x] Reproduce metadata copying with source/source and source/view controls; inspect Apple's library source and xattr callbacks. Add permanent controls for resource-fork EOF offsets; document the public macOS 26 callback boundary instead of hiding the fork or claiming a driver fix.
- [x] Add opt-in everyday workflow probes and safe cleanup, then run them through the installed signed baseline. Record the precise boundary of each result. Fix the independently confirmed Git creation-descriptor bug with a red/green direct regression.
- [x] Prepare repeatable universal unsigned release builds and a read-only signed-app verification gate. Exercise its refusal on the unsigned app. Newly signed mounted preallocation remains blocked unless an authorized signing identity is supplied.
- [ ] Finalize license and identifiers from user details where available; otherwise complete the source-release checklist, build artifacts and publishing instructions with explicit remaining prerequisites.
- [x] Run appropriate direct/mounted tests, unsigned build, smoke checks, independent review and update verification evidence.

## Evidence and rulings

- Metadata controls pass without a resource fork and for source-to-source/source-to-view fork copies. Source EOF-position xattr read returns zero; view returns EINVAL. Apple's copyfile_rsrc reads until zero using nonzero offsets; FSKit 26's callback has no position. Ruling: preserve forks and report this limit, not a speculative fix or discarded metadata.
- Git creates 0444 object files then writes via its creation descriptor. The extension closed that descriptor and reopened after chmod, causing EACCES. Ruling: transfer its ownership into FSNode before final attributes, close on corresponding close/reclaim; regression proves writes persist and a later write-open fails.
- Compiler output acquires sandbox quarantine on the old signed build; removing quarantine from one fresh disposable binary permits execution. Ruling: add Apple's public executable-file entitlement, do not remove production/source quarantine. Its effect remains a signed-build validation gate.
- Installed baseline: editor atomic save/watchers, 32 MiB copy and busy-unmount checks pass; complete workflows exit 1 for old Git/executable failures. Permanent fidelity strict mode exits 2 with nine limits, remount recovery passes, cleanup leaves no mounts.
- 52 direct tests, universal unsigned Release/package, SHA-256 verification, CLI smoke and syntax checks pass. Reviewer-identified Git environment routing, per-slice minimum-OS verification and namespaced debug entitlement checks are addressed. No signing/install/publish/commit performed.
- License and GitHub publisher details remain pending user input. An authorized publisher's signing setup is required to exercise the newly built extension, notarization acceptance and clean-machine distribution. The release checklist records each gate separately; unsigned artifacts are explicitly not an installable release.
