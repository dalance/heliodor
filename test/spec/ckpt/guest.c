/*
 * QEMU user-mode plugin: hide the host from the guest where glibc would let
 * it change the instruction stream.
 *
 *   riscv_hwprobe      fails with ENOSYS, as on Linux before 6.4. QEMU
 *                      answers it with fast misaligned access and the host
 *                      CPU's extensions, which would steer glibc's ifuncs to
 *                      routines the target system does not pick.
 *   readlinkat of      fails with ENOENT. Static glibc reads it at startup,
 *   /proc/self/exe     so the length of the run directory's path would show.
 *   fstat, newfstatat  report a 4096-byte st_blksize, which stdio sizes its
 *                      buffers by, whatever the host file system says.
 *   clock_gettime,     read a virtual clock that starts at a fixed time and
 *   gettimeofday,      advances 1 ms per call, so that timing code (Fortran
 *   times, getrusage   runtimes, printed run times) takes the same path.
 *   nanosleep,         advance the virtual clock by the request at once.
 *   clock_nanosleep
 *
 * The stat calls are answered here rather than patched on return, because
 * the other plugins' return callbacks may run first. With log=<file> it
 * writes "nr count" for every syscall number the guest made at exit.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

#include <glib.h>
#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

#define NR_READLINKAT 78
#define NR_NANOSLEEP 101
#define NR_CLOCK_GETTIME 113
#define NR_CLOCK_NANOSLEEP 115
#define NR_TIMES 153
#define NR_GETRUSAGE 165
#define NR_GETTIMEOFDAY 169
#define NR_NEWFSTATAT 79
#define NR_FSTAT 80
#define NR_RISCV_HWPROBE 258
#define NR_STATX 291
#define GUEST_AT_FDCWD (-100)
#define GUEST_AT_SYMLINK_NOFOLLOW 0x100
#define GUEST_AT_EMPTY_PATH 0x1000
#define BLKSIZE 4096
#define NR_MAX 512
#define CLOCK_BASE_NS 1000000000000000000ULL
#define CLOCK_STEP_NS 1000000ULL
#define TICK_NS 10000000ULL

/* riscv64's struct stat (asm-generic). */
struct guest_stat {
    uint64_t dev, ino;
    uint32_t mode, nlink, uid, gid;
    uint64_t rdev, pad1;
    int64_t size;
    int32_t blksize, pad2;
    int64_t blocks;
    int64_t atime;
    uint64_t atime_nsec;
    int64_t mtime;
    uint64_t mtime_nsec;
    int64_t ctime;
    uint64_t ctime_nsec;
    uint32_t unused[2];
};

static uint64_t counts[NR_MAX];
static uint64_t clock_ns;
static char *log_path;

static bool read_str(uint64_t va, char *s, size_t n)
{
    g_autoptr(GByteArray) buf = g_byte_array_new();
    for (size_t i = 0; i < n; i++) {
        g_byte_array_set_size(buf, 0);
        if (!qemu_plugin_read_memory_vaddr(va + i, buf, 1)) {
            return false;
        }
        s[i] = buf->data[0];
        if (!s[i]) {
            return true;
        }
    }
    return false;
}

static int64_t put(uint64_t va, const void *p, size_t n)
{
    GByteArray data = { .data = (guint8 *)p, .len = n };
    return qemu_plugin_write_memory_vaddr(va, &data) ? 0 : -EFAULT;
}

/* Virtual nanoseconds since the run started. */
static uint64_t now_ns(void)
{
    return clock_ns += CLOCK_STEP_NS;
}

static int64_t sleep_for(uint64_t va)
{
    g_autoptr(GByteArray) buf = g_byte_array_new();
    if (!qemu_plugin_read_memory_vaddr(va, buf, 16)) {
        return -EFAULT;
    }
    int64_t ts[2];
    memcpy(ts, buf->data, sizeof(ts));
    clock_ns += ts[0] * 1000000000ULL + ts[1];
    return 0;
}

static int64_t put_stat(int r, const struct stat *h, uint64_t va)
{
    if (r < 0) {
        return -errno;
    }
    struct guest_stat g = {
        .dev = h->st_dev, .ino = h->st_ino, .mode = h->st_mode, .nlink = h->st_nlink,
        .uid = h->st_uid, .gid = h->st_gid, .rdev = h->st_rdev, .size = h->st_size,
        .blksize = BLKSIZE, .blocks = h->st_blocks,
        .atime = h->st_atim.tv_sec, .atime_nsec = h->st_atim.tv_nsec,
        .mtime = h->st_mtim.tv_sec, .mtime_nsec = h->st_mtim.tv_nsec,
        .ctime = h->st_ctim.tv_sec, .ctime_nsec = h->st_ctim.tv_nsec,
    };
    return put(va, &g, sizeof(g));
}

static bool filter(unsigned int vcpu, int64_t nr, uint64_t a1, uint64_t a2, uint64_t a3,
                   uint64_t a4, uint64_t a5, uint64_t a6, uint64_t a7, uint64_t a8,
                   int64_t *ret, void *ud)
{
    char path[4096];
    struct stat st;
    if (nr >= 0 && nr < NR_MAX) {
        counts[nr]++;
    }
    switch (nr) {
    case NR_RISCV_HWPROBE:
    case NR_STATX:
        *ret = -ENOSYS;
        return true;
    case NR_READLINKAT:
        if (read_str(a2, path, sizeof(path)) && !strcmp(path, "/proc/self/exe")) {
            *ret = -ENOENT;
            return true;
        }
        return false;
    case NR_CLOCK_GETTIME: {
        uint64_t t = now_ns() + ((int)a1 == 0 ? CLOCK_BASE_NS : 0);
        int64_t ts[2] = { t / 1000000000, t % 1000000000 };
        *ret = a2 ? put(a2, ts, sizeof(ts)) : 0;
        return true;
    }
    case NR_NANOSLEEP:
        *ret = sleep_for(a1);
        return true;
    case NR_CLOCK_NANOSLEEP:
        /* TIMER_ABSTIME is not answered: nothing here asks for it. */
        *ret = (int)a2 & 1 ? -EINVAL : sleep_for(a3);
        return true;
    case NR_GETTIMEOFDAY: {
        uint64_t t = now_ns() + CLOCK_BASE_NS;
        int64_t tv[2] = { t / 1000000000, t % 1000000000 / 1000 };
        *ret = a1 ? put(a1, tv, sizeof(tv)) : 0;
        return true;
    }
    case NR_TIMES: {
        int64_t t = now_ns() / TICK_NS;
        int64_t tms[4] = { t, 0, 0, 0 };
        *ret = a1 ? put(a1, tms, sizeof(tms)) : 0;
        if (!*ret) {
            *ret = t;
        }
        return true;
    }
    case NR_GETRUSAGE: {
        uint64_t t = now_ns();
        int64_t ru[18] = { t / 1000000000, t % 1000000000 / 1000 };
        *ret = put(a2, ru, sizeof(ru));
        return true;
    }
    case NR_FSTAT:
        *ret = put_stat(fstat((int)a1, &st), &st, a2);
        return true;
    case NR_NEWFSTATAT: {
        if (!read_str(a2, path, sizeof(path))) {
            *ret = -EFAULT;
            return true;
        }
        int dirfd = (int)a1 == GUEST_AT_FDCWD ? AT_FDCWD : (int)a1;
        int flags = ((int)a4 & GUEST_AT_SYMLINK_NOFOLLOW ? AT_SYMLINK_NOFOLLOW : 0) |
                    ((int)a4 & GUEST_AT_EMPTY_PATH ? AT_EMPTY_PATH : 0);
        *ret = put_stat(fstatat(dirfd, path, &st, flags), &st, a3);
        return true;
    }
    }
    return false;
}

static void at_exit(void *ud)
{
    FILE *f = fopen(log_path, "w");
    if (!f) {
        return;
    }
    for (int i = 0; i < NR_MAX; i++) {
        if (counts[i]) {
            fprintf(f, "%d %" G_GUINT64_FORMAT "\n", i, counts[i]);
        }
    }
    fclose(f);
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info,
                                           int argc, char **argv)
{
    for (int i = 0; i < argc; i++) {
        if (g_str_has_prefix(argv[i], "log=")) {
            log_path = g_strdup(argv[i] + 4);
        }
    }
    qemu_plugin_register_vcpu_syscall_filter_cb(id, filter, NULL);
    if (log_path) {
        qemu_plugin_register_atexit_cb(id, at_exit, NULL);
    }
    return 0;
}
