#include <sys/types.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/event.h>
#include <sys/wait.h>
#include <copyfile.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include <time.h>

static void check(int ok, const char *label) {
    if (!ok) { fprintf(stderr, "FAIL %s: %s\n", label, strerror(errno)); exit(1); }
}
static void path(char *out, const char *root, const char *name) {
    check(snprintf(out, 4096, "%s/%s", root, name) < 4096, "fixture path");
}
static int create(const char *path) {
    int fd = open(path, O_CREAT|O_EXCL|O_RDWR|O_CLOEXEC, 0600); check(fd >= 0, "create fixture"); return fd;
}
static void same_bytes(const char *a, const char *b) {
    int first = open(a, O_RDONLY), second = open(b, O_RDONLY); check(first >= 0 && second >= 0, "open comparison");
    char x[65536], y[65536]; ssize_t n, m;
    do { n = read(first, x, sizeof(x)); m = read(second, y, sizeof(y));
        check(n >= 0 && n == m && !memcmp(x, y, (size_t)n), "exact copied contents");
    } while (n > 0);
    close(first); close(second);
}
int main(int argc, char **argv) {
    if (argc != 4) return 64; setbuf(stdout, NULL);
    char editor[4096], save[4096], source[4096], large[4096], copy[4096];
    path(editor, argv[2], "workflow-editor"); path(save, argv[2], "workflow-save"); path(source, argv[1], "workflow-editor");
    int old = create(editor); check(write(old, "before", 6) == 6 && fsync(old) == 0, "initial editor file");
    int queue = kqueue(), directory = open(argv[2], O_EVTONLY|O_DIRECTORY); check(queue >= 0 && directory >= 0, "editor watchers");
    struct kevent changes[2], events[2];
    EV_SET(&changes[0], old, EVFILT_VNODE, EV_ADD|EV_CLEAR, NOTE_DELETE|NOTE_RENAME, 0, (void*)1);
    EV_SET(&changes[1], directory, EVFILT_VNODE, EV_ADD|EV_CLEAR, NOTE_WRITE, 0, (void*)2);
    check(kevent(queue, changes, 2, NULL, 0, NULL) == 0, "register editor watchers");
    int replacement = create(save); check(write(replacement, "after!", 6) == 6 && fsync(replacement) == 0 && close(replacement) == 0, "editor temporary save");
    check(rename(save, editor) == 0, "atomic replacement");
    int fd = open(source, O_RDONLY); char content[6]; check(fd >= 0 && read(fd, content, 6) == 6 && !memcmp(content, "after!", 6), "atomic save backing content"); close(fd);
    check(pread(old, content, 6, 0) == 6 && !memcmp(content, "before", 6), "old editor descriptor survives replacement");
    int file_event = 0, directory_event = 0; struct timespec start, now; check(clock_gettime(CLOCK_MONOTONIC, &start) == 0, "clock");
    for (;;) {
        check(clock_gettime(CLOCK_MONOTONIC, &now) == 0, "clock");
        long long remaining = 1000000000LL - (now.tv_sec-start.tv_sec)*1000000000LL - (now.tv_nsec-start.tv_nsec);
        if (remaining <= 0 || (file_event && directory_event)) break;
        struct timespec timeout = {remaining/1000000000LL, remaining%1000000000LL};
        int n = kevent(queue, NULL, 0, events, 2, &timeout); if (n < 0 && errno == EINTR) continue; check(n >= 0, "editor events");
        for (int i = 0; i < n; i++) {
            check(!(events[i].flags & EV_ERROR), "editor event error");
            if (events[i].udata == (void*)1 && (events[i].fflags & (NOTE_DELETE|NOTE_RENAME))) file_event = 1;
            if (events[i].udata == (void*)2 && (events[i].fflags & NOTE_WRITE)) directory_event = 1;
        }
    }
    check(file_event && directory_event, "atomic-save file and directory notifications"); close(queue); close(old); close(directory);
    puts("PASS editor atomic replacement, old descriptor and vnode watches");
    path(large, argv[2], "workflow-large"); path(copy, argv[2], "workflow-copy"); path(source, argv[1], "workflow-large");
    fd = create(large); unsigned char bytes[65536]; unsigned int state = 0x13579bdf;
    for (int block = 0; block < 512; block++) {
        for (size_t i = 0; i < sizeof(bytes); i++) { state = state*1664525u+1013904223u; bytes[i] = state>>24; }
        check(write(fd, bytes, sizeof(bytes)) == sizeof(bytes), "32 MiB fixture write");
    }
    check(fsync(fd) == 0 && close(fd) == 0, "large file synchronization");
    check(copyfile(large, copy, NULL, COPYFILE_DATA) == 0, "large file copy");
    same_bytes(large, copy); same_bytes(source, copy); puts("PASS 32 MiB copy and exact source/view contents");
    fd = open(editor, O_RDONLY|O_CLOEXEC); check(fd >= 0, "hold mounted descriptor");
    pid_t pid = fork(); check(pid >= 0, "busy-unmount child");
    if (!pid) { close(fd); execl(argv[3], argv[3], "unmount", argv[2], (char*)NULL); _exit(127); }
    int status; check(waitpid(pid, &status, 0) == pid && WIFEXITED(status), "busy-unmount result");
    check(WEXITSTATUS(status) == 1, "normal unmount rejects held file");
    struct statfs info; check(statfs(argv[2], &info) == 0 && !strcmp(info.f_fstypename, "foldlink"), "busy view remains mounted");
    check(pread(fd, content, 6, 0) == 6 && !memcmp(content, "after!", 6), "busy descriptor remains readable"); close(fd);
    puts("PASS busy normal unmount preserves mount and open descriptor"); return 0;
}
