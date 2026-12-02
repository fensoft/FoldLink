# Filesystem behavior and verification limits

FoldLink presents directory contents through FSKit. It does not create another kernel name for the same APFS vnode and should not be advertised as identical to Linux `mount --bind`.

## Implemented

- Regular files, directories, symlinks, in-volume hard links, attributes, filesystem statistics, and extended attributes.
- macOS 26 FSKit preallocation forwarding using `F_PREALLOCATE`, including contiguous, all-or-nothing and persistent allocation flags. Allocation from physical EOF is supported without changing logical file size. Requests without the FSKit `fromEOF` flag return `ENOTSUP`: Darwin's other allocation mode addresses the volume, not a logical file offset. Backing-filesystem errors propagate.
- Descriptor-based item identity, with separate read/write descriptors while open. Rename and unlink preserve already-open I/O.
- Raw filename bytes, descriptor-relative operations, serialized access to a volume's internal state, and verification of the opened inode before I/O.
- Read-only enforcement in mutation handlers using the activation options. Mounts request `nosuid,nodev`. On the tested macOS version, the system's read-only volume flag remains false even for a mount requested with `rdonly`; writes are still rejected by the extension.
- Finder volume names match the original target folder name.
- Optional per-configuration mounting at user login through a bundled background LaunchAgent; the GUI need not be open. Failures are retried briefly, then logged. No pre-login or root service is installed.
- Conservative path and recursion checks before mounting. Preflight cannot prevent a malicious process from replacing directories concurrently; the system call is authoritative.

## Not guaranteed

- Multiple simultaneous views of the same source: FSKit rejected the second mount with `Resource busy` on macOS 26.5.2. The ordinary integration script now uses sequential mounts; simultaneous mounting is an explicit opt-in check.
- Shared inode identity with the source, hard links across the mount boundary, or cross-filesystem rename. Such operations may return `EXDEV`.
- Complete ACL, resource-fork, Finder metadata, sparse-file, file-lock, memory-mapping, or file-event fidelity. Extended attributes are forwarded, but that does not establish all higher-level metadata semantics.
- Special-file creation, volume renaming, or block-device operations. Unsupported operations return errors. Ownership and permission failures from the backing filesystem propagate.
- Multi-user administration, pre-login mounting, arbitrary system mount options, or forced unmounts.
- Mounting from a sandboxed App Store host. The initial host and CLI are unsandboxed; the extension remains sandboxed.

Files that a process has already opened retain descriptors. If another process renames a file directly in the backing tree before the extension opens it for data I/O, the extension can return `ENOENT` or `ESTALE`; it will not silently open a replacement inode under the old path. Unlinked files cannot be newly opened by path.

## macOS 26 measurements

The permanent `scripts/fidelity.sh` harness and `Tests/MountedTests/fidelity.c` probe exercise the kernel boundary on disposable mounts. Measurements on macOS **26.5.2**, using the previously installed signed development extension on December 2, 2026:

| Area | Measured result | Boundary |
| --- | --- | --- |
| External data edits | A previously read mounted file remained stale after a direct source write and `fsync`, including after closing/reopening the reader. | Close applications using the view, unmount normally, then mount again. The probe verifies that remount exposes the last source contents. |
| Resource forks | Setting the resource-fork xattr through the view reached the source; reading the named `..namedfork/rsrc` path worked. | Small basic fork operations only; this does not prove arbitrary fork sizes, offsets or all applications. |
| Finder metadata | Exact FinderInfo and tag xattr bytes reached the source. | This does not establish Finder UI refresh, indexing, aliases, bundles or all metadata-copy behavior. |
| Copying | `copyfile` copied data, FinderInfo and tags without a resource fork. Source-to-source and source-to-view copies with a fork passed. Copying a fork out of the view returned `EINVAL`. | Reading the fork xattr at its EOF offset returns zero on the source but `EINVAL` through the mount. Apple's copy loop makes this nonzero-offset read. The separate quarantine callback warning is not the established failure point. |
| Sparse files | A 1 GiB logical file with a final-byte write occupied 16 KiB on the APFS source; a hole read as zero. | Allocation depends on the backing filesystem. Hole punching, cloning and sparse-preserving copies are not established. |
| Preallocation | The baseline installed build lacked the operation. The subsequently installed signed development build passes `F_PREALLOCATE` through the mounted path. | Physical-EOF allocation is supported; other offset modes return `ENOTSUP`. Public-release validation must use the exact signed candidate. |
| Memory mapping | A shared writable 4 KiB mapping followed by `msync(MS_SYNC)` updated the source. | No guarantee for coherent mappings across both paths, concurrent truncation, executable mappings or all mmap flags. |
| Locks | `flock` and POSIX byte-range locks excluded a second process using the same view. Both allowed a competing lock through the other source/view path. | The source and view have distinct kernel lock domains. Writers must consistently use one path. |
| ACLs | A source allow ACL was invisible through the view; applying it through the view returned `ENOTSUP`. | UID/GID/mode forwarding is not ACL forwarding. Backing operations run with the extension's identity and are subject to its permissions; this is not multi-user authorization fidelity. |
| File events | A direct source write produced a source `NOTE_WRITE`, but no view `NOTE_WRITE` in the one-second observation window. Writes through the view did produce a view event. | Editors/watchers attached to the view can miss source edits. FSEvents, rename/delete and directory-event combinations are not established. |

The default harness reports these as `LIMIT`, not a full-fidelity pass. Strict mode (`FOLDLINK_REQUIRE_FIDELITY=1`) exits 2 when any limit is measured. A control check or unexpected error fails the run. Cleanup verifies that no mount remains beneath the marked fixture root before deleting exact test filenames; a busy mount, failed mount-table query or unexpected file retains data and fails cleanup.

The expanded probe separately reports the resource-fork offset limitation and the failed copy, giving nine limits on the older installed build. The macOS 26 `getXattr` operation returns a whole `Data` value and exposes no xattr position parameter; this implementation cannot repair the observed offset behavior in its callback. Do not suppress `com.apple.ResourceFork` from xattr listings to make copying appear successful: that would silently lose data. Copying from the original source path works in the disposable control. Basic named-fork reads do not establish streaming fork-copy fidelity. See [Apple's copy loop](https://github.com/apple-oss-distributions/copyfile/blob/main/copyfile.c) (`copyfile_rsrc`) and the [FSKit xattr contract](https://developer.apple.com/documentation/fskit/fsvolume/xattroperations/getxattr%28named%3Aof%3Areplyhandler%3A%29).

## Everyday workflows

`scripts/workflows.sh` exercises Git's working tree **and object database** through the mount, compilation/linking/execution, atomic editor saves, file/directory vnode watchers, a 32 MiB byte-for-byte copy and normal unmount with an open file. It reports actual failures and exits nonzero, rather than treating a failed Git/compile workflow as an accepted fidelity limit.

The installed older build passed atomic replacement with the old descriptor still readable, file/directory notifications, the large copy, and busy-unmount protection followed by normal unmount after closing. Git failed to write an object created with mode `0444`. The extension previously closed the descriptor returned by creation, then tried to reopen it for writing after applying `0444`. The source fix transfers that descriptor to the item until close, with a direct regression proving initial writes succeed and a subsequent write-open is denied.

Compiler output on the older build acquired sandbox quarantine metadata and execution failed in the immediate workflow. In a separate disposable control, removing that one generated binary's quarantine allowed execution through both paths. No production code removes quarantine. The extension now declares `com.apple.security.files.user-selected.executable`, which [Apple documents for sandboxed apps creating executable files](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html). This signing-entitlement change requires a newly signed mounted test; it must not be presented as a verified fix on the old installed build.

After explicit authorization for a local development signing/install, the new installed build passes the complete workflow harness: Git init/add/commit/checkout/fsck, compilation/linking/execution, atomic saves and vnode watches, a 32 MiB exact copy, and busy-unmount protection. Mounted preallocation passes too. No quarantine removal is performed by that harness. Strict fidelity still exits 2 with **eight limits**: the prior nine baseline limits minus missing preallocation. Cache coherence, ACLs, source/view lock domains, external notifications and resource-fork offset copying remain limited. These local development results must be repeated on a publisher's public-release candidate.

## Cache recovery and concurrent access

Use the mounted path consistently while mounted. Avoid editing the source behind an open view, particularly when applications rely on caches, mmap, locks or file watching. If a source-side edit is necessary, close applications using the view and unmount first. If a stale read has already occurred, close readers, unmount normally, and remount the saved configuration. This recovers current data in the probe; it does not reconcile application buffers or conflicting edits. A busy unmount must be resolved by closing the holders, without forcing it.

There is no transparent cache invalidation fix implemented for macOS 26. Disposable experiments with reader `F_NOCACHE` and vnode `F_GLOBAL_NOCACHE` made the first external edit visible, but later edits were still stale after reopening. Those flags are not a general workaround for other applications. Polling, rewriting source data to manufacture events, and holding uncached readers are not used.

## Public FSKit API boundary

The macOS 26 SDK exposes preallocation but no ACL get/set operation, external vnode-notification operation, or lock-forwarding callback. [Apple DTS confirms the absence of a public external vnode notification facility](https://developer.apple.com/forums/thread/832647). The [`FSVolume.DataCacheHandler` cache negotiation/invalidation API](https://developer.apple.com/documentation/fskit/fsvolume/datacachehandler) is available starting with macOS 27, so this project does not adopt it or raise its macOS 26 minimum. Attribute-result invalidation is not kernel data-cache invalidation.

Complete cross-path lock coherence would require both paths to participate in the same locking mechanism; FSKit's distinct vnode cannot be made identical to the source vnode by forwarding ordinary reads and writes. No source-side lock monitor can reliably intercept all clients. Use one access path for cooperating writers. The tests retain the source/view exclusion checks so a future implementation or platform change can be measured.

## Release checklist

- Build universal release binaries and sign the app, embedded CLI, and extension with suitable identities and entitlements.
- Install the signed app, enable its extension, and exercise UI and CLI on supported macOS versions.
- Run sequential integration and fidelity tests; attempt multiple mounted views separately. Record stale content, attributes and directory entries, and all reported limits. Run the preallocation probe against the newly signed build before advertising mounted support.
- Measure file events with an editor/watcher and check Git, compiler, and interpreter workflows relevant to the advertised use.
- Exercise busy unmounts and process/extension shutdown. Verify test cleanup cannot delete data through a still-mounted view.
- Document observed limits before describing the tool as suitable for simultaneous writers or valuable data.
