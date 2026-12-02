// Real mounted tests: unlike direct extension tests, these cross the FSKit kernel boundary.
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <sys/event.h>
#include <sys/file.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <sys/acl.h>
#include <copyfile.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
#include <time.h>

static int limits;
static void check(int ok, const char *label) {
    if (!ok) { fprintf(stderr, "FAIL %s: %s\n", label, strerror(errno)); exit(1); }
}
static void report(int ok, const char *label) {
    printf("%s %s\n", ok ? "PASS" : "LIMIT", label);
    if (!ok) limits++;
}
static void path(char *out, const char *root, const char *name) {
    check(snprintf(out, 4096, "%s/%s", root, name) < 4096, "path length");
}
static int open_file(const char *name, int flags) {
    int fd = open(name, flags | O_CLOEXEC, 0600); check(fd >= 0, "open fixture"); return fd;
}
static void write_bytes(const char *name, const char *bytes) {
    int fd = open_file(name, O_WRONLY);
    check(pwrite(fd, bytes, 6, 0) == 6 && fsync(fd) == 0, "write fixture");
    check(close(fd) == 0, "close fixture");
}
static int reads(const char *name, const char *expected) {
    char bytes[6]; int fd = open_file(name, O_RDONLY);
    check(pread(fd, bytes, sizeof(bytes), 0) == sizeof(bytes), "read fixture");
    check(close(fd) == 0, "close reader"); return !memcmp(bytes, expected, sizeof(bytes));
}
static long long monotonic_ns(void) {
    struct timespec now; check(clock_gettime(CLOCK_MONOTONIC, &now) == 0, "monotonic clock");
    return now.tv_sec * 1000000000LL + now.tv_nsec;
}
static int wait_events(int queue, int wanted) {
    long long deadline = monotonic_ns() + 1000000000LL; int seen = 0;
    while ((seen & wanted) != wanted) {
        long long remaining = deadline - monotonic_ns(); if (remaining <= 0) break;
        struct timespec timeout = {remaining / 1000000000LL, remaining % 1000000000LL};
        struct kevent events[2]; int n = kevent(queue, NULL, 0, events, 2, &timeout);
        if (n < 0 && errno == EINTR) continue;
        check(n >= 0, "wait for vnode events"); if (!n) break;
        for (int i = 0; i < n; i++) {
            check(!(events[i].flags & EV_ERROR), "vnode event error");
            if (events[i].fflags & NOTE_WRITE) seen |= events[i].udata == (void*)1 ? 1 : 2;
        }
    }
    return seen;
}
static int take_lock(int fd, int posix) {
    struct flock range = { .l_type = F_WRLCK, .l_whence = SEEK_SET, .l_start = 0, .l_len = 1 };
    return posix ? fcntl(fd, F_SETLK, &range) : flock(fd, LOCK_EX | LOCK_NB);
}
static int lock_conflicts(const char *a, const char *b, int posix) {
    int fd = open_file(a, O_RDWR); check(take_lock(fd, posix) == 0, "initial lock");
    pid_t pid = fork(); check(pid >= 0, "fork lock contender");
    if (!pid) {
        close(fd); int other = open(b, O_RDWR);
        if (other < 0) _exit(3);
        int result = take_lock(other, posix), error = errno; close(other);
        _exit(result == 0 ? 0 : (error == EWOULDBLOCK || error == EACCES ? 2 : 3));
    }
    int status; check(waitpid(pid, &status, 0) == pid && WIFEXITED(status), "wait for lock contender");
    check(close(fd) == 0, "release lock");
    check(WEXITSTATUS(status) != 3, "contending lock"); return WEXITSTATUS(status) == 2;
}
static int copy_status(int what, int stage, copyfile_state_t state, const char *from, const char *to, void *context) {
    (void)from; (void)to; (void)context;
    if (what == COPYFILE_COPY_XATTR && stage == COPYFILE_ERR) {
        int saved = errno; char *name = NULL;
        copyfile_state_get(state, COPYFILE_STATE_XATTRNAME, &name);
        printf("DETAIL copyfile xattr %s: %s\n", name ? name : "(unknown)", strerror(saved));
        errno = saved;
    }
    return COPYFILE_CONTINUE;
}
static void metadata(const char *source, const char *view, const char *copy, const char *control) {
    const char fork[] = "resource-fork";
    unsigned char finder[32] = {0}; finder[9] = 2; // Finder label flag, otherwise blank FinderInfo.
    const char tags[] = "<?xml version=\"1.0\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\"><array><string>FoldLink\n6</string></array></plist>";
    const char *names[] = {"com.apple.ResourceFork", "com.apple.FinderInfo", "com.apple.metadata:_kMDItemUserTags"};
    const void *values[] = {fork, finder, tags};
    size_t sizes[] = {sizeof(fork)-1, sizeof(finder), sizeof(tags)-1};
    // First isolate ordinary metadata copying from resource-fork offsets.
    for (int i = 1; i < 3; i++) {
        check(setxattr(view, names[i], values[i], sizes[i], 0, 0) == 0, "set metadata through view");
        char buffer[512]; ssize_t size = getxattr(source, names[i], buffer, sizeof(buffer), 0, 0);
        check(size == (ssize_t)sizes[i] && !memcmp(buffer, values[i], sizes[i]), "backing metadata roundtrip");
    }
    // COPYFILE_ALL includes ACLs, which FSKit 26 does not expose.
    check(copyfile(view, copy, NULL, COPYFILE_DATA | COPYFILE_XATTR) == 0, "copy data and metadata without a resource fork");
    struct stat original_stat, copy_stat;
    check(stat(view, &original_stat) == 0 && stat(copy, &copy_stat) == 0 && original_stat.st_size == copy_stat.st_size, "copied data size");
    check(reads(copy, "origin"), "copied data contents");
    for (int i = 1; i < 3; i++) {
        char buffer[512]; ssize_t size = getxattr(copy, names[i], buffer, sizeof(buffer), 0, 0);
        check(size == (ssize_t)sizes[i] && !memcmp(buffer, values[i], sizes[i]), "copied ordinary metadata contents");
    }
    report(1, "copyfile data, FinderInfo and tags without a resource fork");
    check(setxattr(view, names[0], fork, sizes[0], 0, 0) == 0, "set resource fork through view");
    char fork_buffer[64];
    check(getxattr(source, names[0], fork_buffer, sizeof(fork_buffer), 0, 0) == (ssize_t)sizes[0] && !memcmp(fork_buffer, fork, sizes[0]), "backing resource fork contents");
    report(1, "resource fork, FinderInfo and tag xattrs reach source");
    check(copyfile(source, control, NULL, COPYFILE_DATA | COPYFILE_XATTR) == 0, "source-to-source resource-fork copy control");
    check(copyfile(source, copy, NULL, COPYFILE_DATA | COPYFILE_XATTR) == 0, "source-to-view resource-fork copy");
    check(getxattr(copy, names[0], fork_buffer, sizeof(fork_buffer), 0, 0) == (ssize_t)sizes[0] && !memcmp(fork_buffer, fork, sizes[0]), "inbound copied resource fork contents");
    report(1, "source-to-source and source-to-view resource-fork copying");
    check(getxattr(source, names[0], fork_buffer, sizeof(fork_buffer), (uint32_t)sizes[0], 0) == 0, "source resource-fork EOF offset control");
    ssize_t eof = getxattr(view, names[0], fork_buffer, sizeof(fork_buffer), (uint32_t)sizes[0], 0);
    if (eof < 0) check(errno == EINVAL || errno == ENOTSUP, "resource-fork offset unexpected failure");
    else check(eof == 0, "resource-fork EOF data");
    report(eof == 0, "resource-fork EOF xattr offset through view");
    copyfile_state_t state = copyfile_state_alloc(); check(state != NULL, "copy state");
    check(copyfile_state_set(state, COPYFILE_STATE_STATUS_CB, (void*)copy_status) == 0, "copy callback");
    int copied = copyfile(view, copy, state, COPYFILE_XATTR);
    int copy_error = errno; copyfile_state_free(state); errno = copy_error;
    if (copied < 0) {
        check(errno == EINVAL || errno == ENOTSUP, "copy metadata unexpected failure");
        printf("DETAIL copyfile xattrs: %s\n", strerror(errno));
    } else {
        for (int i = 0; i < 3; i++) {
            char buffer[512]; ssize_t size = getxattr(copy, names[i], buffer, sizeof(buffer), 0, 0);
            check(size == (ssize_t)sizes[i] && !memcmp(buffer, values[i], sizes[i]), "copied metadata roundtrip");
        }
    }
    report(copied == 0, "copyfile xattrs (ACL copying excluded)");
    char named[4096]; check(snprintf(named, sizeof(named), "%s/..namedfork/rsrc", view) < (int)sizeof(named), "fork path");
    int fd = open(named, O_RDONLY); int ok = 0;
    if (fd >= 0) {
        char bytes[64]; ssize_t n = read(fd, bytes, sizeof(bytes));
        check(n == sizeof(fork)-1 && !memcmp(bytes, fork, sizeof(fork)-1), "named resource-fork contents"); close(fd); ok = 1;
    } else { check(errno == ENOTSUP || errno == ENOENT || errno == ENOTDIR, "named fork unexpected failure"); }
    report(ok, "named resource-fork path");
}
static int acl_entries(acl_t acl) {
    acl_entry_t entry; int count = 0, result = acl_get_entry(acl, ACL_FIRST_ENTRY, &entry);
    while (result == 0) { count++; result = acl_get_entry(acl, ACL_NEXT_ENTRY, &entry); }
    return count;
}
int main(int argc, char **argv) {
    setbuf(stdout, NULL); if (argc != 4) return 64;
    char source[4096], view[4096], copy[4096], control[4096], sparse[4096], backing[4096], cache[4096], source_cache[4096];
    path(source, argv[1], "fidelity-file"); path(view, argv[2], "fidelity-file");
    path(cache, argv[2], "fidelity-cache"); path(source_cache, argv[1], "fidelity-cache");
    if (!strcmp(argv[3], "after-remount")) {
        check(reads(cache, "notify"), "remount exposes last direct source edit");
        report(1, "normal unmount/remount recovers source data"); return 0;
    }
    check(!strcmp(argv[3], "probe"), "probe mode");
    write_bytes(source, "origin");
    path(copy, argv[2], "fidelity-copy"); path(control, argv[1], "fidelity-control"); metadata(source, view, copy, control);
    int fd = open_file(view, O_RDWR);
    void *mapping = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    check(mapping != MAP_FAILED, "shared mmap"); memcpy(mapping, "mapped", 6);
    check(msync(mapping, 4096, MS_SYNC) == 0 && munmap(mapping, 4096) == 0 && close(fd) == 0, "msync and unmap");
    check(reads(source, "mapped"), "mapped write reaches backing file"); report(1, "mmap MAP_SHARED and msync writeback");
    check(lock_conflicts(view, view, 0), "same-view flock conflict"); report(1, "same-view flock exclusion");
    report(lock_conflicts(source, view, 0), "source/view flock exclusion");
    check(lock_conflicts(view, view, 1), "same-view POSIX byte-range lock conflict"); report(1, "same-view POSIX byte-range lock exclusion");
    report(lock_conflicts(source, view, 1), "source/view POSIX byte-range lock exclusion");
    path(sparse, argv[2], "fidelity-sparse"); path(backing, argv[1], "fidelity-sparse");
    fd = open_file(sparse, O_CREAT | O_EXCL | O_RDWR); off_t logical = 1024LL*1024*1024;
    check(ftruncate(fd, logical) == 0 && pwrite(fd, "x", 1, logical-1) == 1 && fsync(fd) == 0, "create sparse file");
    char hole = 1; check(pread(fd, &hole, 1, logical/2) == 1 && hole == 0 && close(fd) == 0, "read sparse hole");
    struct stat st; check(stat(backing, &st) == 0 && st.st_size == logical, "sparse backing size");
    report(st.st_blocks * 512LL < logical/16, "sparse allocation preserved on backing filesystem");
    path(sparse, argv[2], "fidelity-preallocate"); fd = open_file(sparse, O_CREAT | O_EXCL | O_RDWR);
    fstore_t store = { .fst_flags = F_ALLOCATEALL | F_ALLOCATEPERSIST, .fst_posmode = F_PEOFPOSMODE, .fst_length = 65536 };
    int result = fcntl(fd, F_PREALLOCATE, &store), allocation_error = errno;
    if (result < 0) check(allocation_error == ENOTSUP || allocation_error == EINVAL, "preallocate unexpected failure");
    check(fstat(fd, &st) == 0 && st.st_size == 0, "preallocate preserves logical size");
    report(result == 0 && store.fst_bytesalloc >= 65536, "F_PREALLOCATE forwarding (older builds may lack operation)"); close(fd);
    acl_t source_acl = acl_get_file(source, ACL_TYPE_EXTENDED);
    check(source_acl != NULL && acl_entries(source_acl) > 0, "source ACL fixture");
    acl_t view_acl = acl_get_file(view, ACL_TYPE_EXTENDED);
    if (!view_acl) {
        int acl_error = errno;
        // Darwin may express an unavailable extended ACL as ENOENT even when
        // the file exists. Do not mistake a missing fixture for this limit.
        check((acl_error == ENOTSUP || acl_error == ENOENT) && stat(view, &st) == 0, "ACL query unexpected failure");
    }
    char *source_text = acl_to_text(source_acl, NULL), *view_text = view_acl ? acl_to_text(view_acl, NULL) : NULL;
    check(source_text != NULL, "source ACL text");
    report(view_text && !strcmp(source_text, view_text), "source ACL visible through view");
    acl_free(source_text); if (view_text) acl_free(view_text);
    result = acl_set_file(view, ACL_TYPE_EXTENDED, source_acl);
    if (result < 0) check(errno == ENOTSUP, "ACL update unexpected failure");
    report(result == 0, "ACL update accepted through view"); if (view_acl) acl_free(view_acl); acl_free(source_acl);
    check(reads(cache, "before"), "warm cache fixture"); write_bytes(source_cache, "direct");
    report(reads(cache, "direct"), "warm view reads external source edits");
    int sfd = open_file(source_cache, O_EVTONLY), vfd = open_file(cache, O_EVTONLY), queue = kqueue();
    check(queue >= 0, "kqueue"); struct kevent changes[2], events[2];
    EV_SET(&changes[0], sfd, EVFILT_VNODE, EV_ADD|EV_CLEAR, NOTE_WRITE, 0, (void*)1);
    EV_SET(&changes[1], vfd, EVFILT_VNODE, EV_ADD|EV_CLEAR, NOTE_WRITE, 0, (void*)2);
    check(kevent(queue, changes, 2, NULL, 0, NULL) == 0, "register vnode watches"); write_bytes(source_cache, "notify");
    int observed = wait_events(queue, 3);
    check(observed & 1, "backing vnode notification control"); report(observed & 2, "external edit delivers view NOTE_WRITE");
    // Drain any remaining external events before checking the mounted write path.
    struct timespec immediate = {0, 0};
    int n;
    while ((n = kevent(queue, NULL, 0, events, 2, &immediate)) > 0) {}
    check(n == 0, "drain events"); write_bytes(cache, "viewio");
    observed = wait_events(queue, 2);
    check((observed & 2) && reads(source_cache, "viewio"), "mounted write NOTE_WRITE and backing writeback");
    report(1, "mounted write delivers view NOTE_WRITE");
    close(queue); close(sfd); close(vfd);
    write_bytes(source_cache, "notify");
    printf("Observed limitations: %d\n", limits); return limits ? 2 : 0;
}
