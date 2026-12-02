# macOS 26 filesystem fidelity implementation plan

> **For agentic workers:** Use executing-plans inline, followed by one independent review.

**Goal:** Complete the four requested fidelity priorities without raising the macOS 26 minimum or using the publisher's signing identity.

**Architecture:** Keep FSKit 26 public APIs. Add explicit preallocation forwarding where supported. Exercise real mounted behavior using a disposable native test program and fail-closed cleanup, separating successful checks from observed platform limitations. Retain normal unmount/remount as the tested recovery for cached source edits; do not pretend polling or per-reader cache flags fix all applications.

**Tech stack:** Swift, FSKit 26, Darwin C APIs, shell integration harness.

**Spec:** The user approved priorities 1–4 (cache consistency/workaround; permanent mounted fidelity tests; ACL and notification investigation; cross-path locking investigation), and requires macOS 26 support.

## Constraints and review focus

- No macOS 27 APIs, private frameworks, own-certificate signing, forced unmounts, or mutation of users' source files.
- Preserve the existing staged initial repository; edits from this task remain reviewable.
- Cleanup only marked test directories and exact test filenames after verifying mounts are gone.
- Distinguish unsupported behavior from successful checks; strict fidelity mode must reject known limits.
- Test same-view and source-versus-view locking independently, and cache data and notifications independently.
- Do not advertise sparse-file/preallocation/metadata fidelity beyond observed tests.

## Tasks

- [x] Investigate public macOS 26 cache controls, ACL interfaces, vnode notifications and lock forwarding. Record supported boundaries and reliable remount recovery.
- [x] Add failing direct preallocation tests; implement the FSKit preallocation operation against the backing descriptor with read-only checks and validated flags/lengths. Honor `fromEOF` by ignoring the offset.
- [x] Add a permanent mounted native fidelity probe covering metadata/resource forks/copy, sparse files, preallocation, mmap, locks, stale reads and vnode notifications, plus post-remount recovery. Harden and test cleanup for the additional fixtures.
- [x] Make ordinary integration tests sequential so FSKit's same-resource restriction does not prevent readonly coverage; retain an explicit multiview opt-in check.
- [x] Update documentation and verification results; run direct tests, unsigned build, real installed-version probes, and independent review. Do not install an unsigned extension or restore a personal team.

## Evidence and rulings

- Installed macOS 26.5.2 baseline: sparse 1 GiB file used 16 KiB, basic resource-fork xattrs and mmap/msync succeeded; same-view flock conflicts, source/view flock does not; source ACL invisible and chmod ACL update ENOTSUP; direct source edit left stale data and delivered no view vnode event.
- Per-reader F_NOCACHE and vnode F_GLOBAL_NOCACHE experiments returned fresh first reads, but a subsequent source edit remained stale after reopening. This is not a general application-transparent cache fix.
- Apple's DTS confirms there is no public external vnode notification facility (forums/thread/832647). FSKit 26 headers expose no ACL get/set or lock-forwarding operation. Existing backing ACL enforcement remains subject to the extension's user identity.
- Ruling: no background reader or synthetic event writes; those would not reliably fix coherence and can change file contents, locking or app behavior. Test normal remount recovery instead.
- Permanent probe confirms normal remount recovery, named resource-fork access, basic metadata, sparse holes and mmap/msync writeback. Both flock and POSIX range locks have separate source/view lock domains. View writes deliver NOTE_WRITE; external writes do not within the one-second observation window.
- Metadata copy reports EINVAL with a quarantine EPERM callback; disclose this unresolved limitation rather than infer complete copy fidelity from xattr roundtrips.
- Independent review caught a kevent timing race. Fixed by aggregating events against a monotonic deadline; added copied-content checks and explicit unexpected-error handling for named forks and ACL queries. Strict probe reports eight limits on the old installed build and exits 2 after normal cleanup.
- Final verification: 47 package tests pass; unsigned app/CLI/extension build succeeds; CLI smoke, shell syntax and explicit macOS 26 probe compilation pass. Sequential installed-version integration passes. Independent follow-up review reports no remaining important issues. Mounted verification of the new preallocation operation remains a release prerequisite requiring a newly signed extension.
