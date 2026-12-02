# FoldLink 0.1.0 experimental release checklist

This is a reviewable release checklist, not evidence that a public binary is ready.

Local development follow-up: after explicit signing authorization for a local install only, the new development build passes mounted preallocation and the complete Git/compiler/editor/copy/busy-unmount workflow harness. Strict fidelity retains eight limits. The public-candidate gates below must still be repeated using the publisher's exact signed release; local approval does not authorize distribution with the user's certificate.

## Source publication

- [x] Original code uses the root MIT license; README and contribution instructions agree. Apple's adapted-code license and notices are preserved.
- [x] GitHub destination: [fensoft/FoldLink](https://github.com/fensoft/FoldLink). Publication is source only; binary distribution is out of scope.
- [ ] For any future binary release, choose publisher-owned identifiers and update the related references listed in [distribution](distribution.md).
- [x] Keep macOS 26.0 and public FSKit APIs.
- [x] Keep signing credentials, profiles, generated builds, scratch files and unselected icons outside the tracked source.
- [x] Include direct tests, unsigned CI builds, native mounted probes and a manually triggered unsigned universal build workflow.
- [ ] Review/stage the final source and create the initial commit, then push to the intended repository when authorized. No commit, push or GitHub publication is performed automatically.

## Signed binary candidate

- [ ] An authorized publisher signs the universal app, CLI and FSKit extension using their identity and matching provisioning. The user's own identity must not be used by this session.
- [ ] Confirm the executable-file entitlement is present and preserves existing quarantine metadata; validate compilation/execution on a fresh fixture.
- [ ] Notarize, staple and pass `scripts/verify-release.sh`.
- [ ] Install and enable that exact candidate on macOS 26; run sequential integration, fidelity and workflow probes against its embedded CLI.
- [ ] Verify new preallocation and the Git `0444` creation-descriptor fix through the mounted path. Direct tests alone are insufficient.
- [ ] Document all fidelity `LIMIT` results. Do not claim transparent source/view cache coherence, ACL forwarding, cross-path locking, external source notifications or complete resource-fork copying.
- [ ] Download the distributed archive on a clean Mac/user account, check Gatekeeper and extension enablement, and exercise UI and CLI.
- [ ] Publish only the validated signed archive with its checksum, source tag and experimental release notes.

## Release note draft

FoldLink 0.1.0 provides a CLI and native UI for FSKit directory views on macOS 26+, with optional mounting at user login. The project is experimental. It is not equivalent to Linux bind mounts: cached source edits can remain stale until remount, source and view locks are independent, ACL forwarding and external change notifications are limited, and nonzero resource-fork xattr reads can fail. See [the tested behavior](limitations.md) before choosing a workflow. Unsigned CI artifacts cannot be installed as supported FSKit releases.
