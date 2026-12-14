/* /init for the heliodor OpenSBI boot: no libc, raw syscalls only.
 *
 * Checks what only a standard SBI firmware provides, and the vector unit
 * under the kernel, then powers off:
 *   - V in user space: the first vector instruction traps and the kernel
 *     enables the vector state; vle32/vadd.vv/vse32 give the sums, and after
 *     a syscall (a vector context save and restore) vmul.vx scales them;
 *   - SBI HSM stop and start: cpu1 goes offline and comes back online
 *     through sysfs (skipped when the system has one CPU);
 *   - cpuidle through SBI HSM suspend: across sleeps of 5 ms, the harts
 *     enter the DT's non-retentive state, which powers a hart down;
 *   - SBI PMU: user-space counts of cycles, instructions and branch misses
 *     over a loop with data-dependent branches are non-zero, and the
 *     instruction count covers the loop;
 *   - RERI in S-mode: a CE injected into the memory system's bank and a UED
 *     into hart 0's bank both reach the heliodor-reri driver through APLIC
 *     source 17 and are counted.
 * On a failure it reboots instead: the DTB's syscon-reboot then writes a
 * failure code where the power-off would write 1, so the boot fails at once.
 *
 * Built with -DGUEST it is the /init of the guest under the test hypervisor,
 * which has neither V, a second hart, the SBI PMU nor the RERI banks: it only
 * reports that user space runs and powers off.
 */

#define SYS_mkdirat         34
#define SYS_mount           40
#define SYS_openat          56
#define SYS_close           57
#define SYS_read            63
#define SYS_write           64
#define SYS_ioctl           29
#define SYS_nanosleep       101
#define SYS_reboot          142
#define SYS_perf_event_open 241

#define AT_FDCWD (-100)
#define O_RDONLY 0
#define O_WRONLY 1

#define LINUX_REBOOT_MAGIC1        0xfee1dead
#define LINUX_REBOOT_MAGIC2        672274793
#define LINUX_REBOOT_CMD_POWER_OFF 0x4321fedc
#define LINUX_REBOOT_CMD_RESTART   0x01234567

#define PERF_TYPE_HARDWARE            0
#define PERF_COUNT_HW_CPU_CYCLES      0
#define PERF_COUNT_HW_INSTRUCTIONS    1
#define PERF_COUNT_HW_BRANCH_MISSES   5
#define PERF_EVENT_IOC_ENABLE         0x2400
#define PERF_EVENT_IOC_DISABLE        0x2401
#define PERF_EVENT_IOC_RESET          0x2403

/* perf_event_attr up to config1 (PERF_ATTR_SIZE_VER0). */
struct perf_attr {
    unsigned int type;
    unsigned int size;
    unsigned long config;
    unsigned long sample_period;
    unsigned long sample_type;
    unsigned long read_format;
    unsigned long flags;
    unsigned int wakeup_events;
    unsigned int bp_type;
    unsigned long config1;
};
#define ATTR_DISABLED       (1UL << 0)
#define ATTR_EXCLUDE_KERNEL (1UL << 5)
#define ATTR_EXCLUDE_HV     (1UL << 6)

#define LOOP_N 20000

static long syscall6(long num, long a0, long a1, long a2, long a3, long a4, long a5) {
    register long _a0 __asm__("a0") = a0;
    register long _a1 __asm__("a1") = a1;
    register long _a2 __asm__("a2") = a2;
    register long _a3 __asm__("a3") = a3;
    register long _a4 __asm__("a4") = a4;
    register long _a5 __asm__("a5") = a5;
    register long _num __asm__("a7") = num;
    __asm__ volatile("ecall"
                     : "+r"(_a0)
                     : "r"(_a1), "r"(_a2), "r"(_a3), "r"(_a4), "r"(_a5), "r"(_num)
                     : "memory");
    return _a0;
}
#define sys3(n, a, b, c) syscall6(n, (long)(a), (long)(b), (long)(c), 0, 0, 0)

/* Kept as a loop: gcc would turn it into a call to strlen, which -nostdlib lacks. */
__attribute__((optimize("no-tree-loop-distribute-patterns")))
static long slen(const char *s) {
    long n = 0;
    while (s[n])
        n++;
    return n;
}

/* gcc zeroes a struct through memset, which -nostdlib lacks. */
__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memset(void *d, int c, unsigned long n) {
    unsigned char *p = d;
    while (n--)
        *p++ = c;
    return d;
}

static void puts_(const char *s) { sys3(SYS_write, 1, s, slen(s)); }

static void putu(const char *name, unsigned long v) {
    char b[24];
    int i = sizeof(b);
    b[--i] = '\n';
    do {
        b[--i] = '0' + v % 10;
        v /= 10;
    } while (v);
    puts_(name);
    sys3(SYS_write, 1, b + i, sizeof(b) - i);
}

static void fail(const char *why) {
    puts_("71s init: FAIL ");
    puts_(why);
    puts_("\n");
    syscall6(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART, 0, 0, 0);
    for (;;)
        ;
}

static int streq(const char *a, const char *b) {
    while (*a && *a == *b)
        a++, b++;
    return *a == *b;
}

/* Reads a short sysfs file into buf, NUL-terminated; -1 if it cannot be opened. */
static long read_file(const char *path, char *buf, long n) {
    long fd = sys3(SYS_openat, AT_FDCWD, path, O_RDONLY);
    if (fd < 0)
        return -1;
    long r = sys3(SYS_read, fd, buf, n - 1);
    sys3(SYS_close, fd, 0, 0);
    buf[r > 0 ? r : 0] = 0;
    return r;
}

static void write_file(const char *path, const char *val, const char *what) {
    long fd = sys3(SYS_openat, AT_FDCWD, path, O_WRONLY);
    long n = slen(val);
    if (fd < 0 || sys3(SYS_write, fd, val, n) != n)
        fail(what);
    sys3(SYS_close, fd, 0, 0);
}

static void set_online(const char *val) {
    long fd = sys3(SYS_openat, AT_FDCWD, "/sys/devices/system/cpu/cpu1/online", O_WRONLY);
    if (fd < 0 || sys3(SYS_write, fd, val, 1) != 1)
        fail("hotplug: write cpu1/online");
    sys3(SYS_close, fd, 0, 0);
}

static int cpu1_is(const char *val) {
    char buf[8];
    read_file("/sys/devices/system/cpu/cpu1/online", buf, sizeof(buf));
    return streq(buf, val);
}

static void check_hotplug(void) {
    char buf[32], all[32];
    sys3(SYS_mkdirat, AT_FDCWD, "/sys", 0755);
    if (syscall6(SYS_mount, (long)"sysfs", (long)"/sys", (long)"sysfs", 0, 0, 0) != 0)
        fail("mount sysfs");
    if (read_file("/sys/devices/system/cpu/cpu1/online", buf, sizeof(buf)) < 0) {
        puts_("71s init: hotplug skipped (one CPU)\n");
        return;
    }
    read_file("/sys/devices/system/cpu/online", all, sizeof(all));
    set_online("0");
    read_file("/sys/devices/system/cpu/online", buf, sizeof(buf));
    if (streq(buf, all) || !cpu1_is("0\n"))
        fail("hotplug: cpu1 still online");
    set_online("1");
    read_file("/sys/devices/system/cpu/online", buf, sizeof(buf));
    if (!streq(buf, all) || !cpu1_is("1\n"))
        fail("hotplug: cpu1 not back online");
    puts_("71s init: hotplug cpu1 off and on\n");
}

static long open_counter(unsigned long config) {
    struct perf_attr a = {0};
    a.type = PERF_TYPE_HARDWARE;
    a.size = sizeof(a);
    a.config = config;
    a.flags = ATTR_DISABLED | ATTR_EXCLUDE_KERNEL | ATTR_EXCLUDE_HV;
    long fd = syscall6(SYS_perf_event_open, (long)&a, 0, -1, -1, 0, 0);
    if (fd < 0)
        fail("pmu: perf_event_open");
    return fd;
}

/* Branches on the low bit of a 16-bit LFSR: about half of them mispredict. */
static unsigned long work(void) {
    unsigned long lfsr = 0xace1, acc = 0;
    for (int i = 0; i < LOOP_N; i++) {
        lfsr = (lfsr >> 1) ^ (-(lfsr & 1) & 0xb400);
        if (lfsr & 1)
            acc += i;
        else
            acc ^= lfsr;
        __asm__ volatile("" : "+r"(acc));
    }
    return acc;
}

static void check_pmu(void) {
    static const unsigned long cfg[3] = {
        PERF_COUNT_HW_CPU_CYCLES, PERF_COUNT_HW_INSTRUCTIONS, PERF_COUNT_HW_BRANCH_MISSES};
    static const char *const name[3] = {
        "71s init: pmu cycles=", "71s init: pmu instructions=", "71s init: pmu branch-misses="};
    long fd[3];
    unsigned long v[3];
    for (int i = 0; i < 3; i++) {
        fd[i] = open_counter(cfg[i]);
        sys3(SYS_ioctl, fd[i], PERF_EVENT_IOC_RESET, 0);
        sys3(SYS_ioctl, fd[i], PERF_EVENT_IOC_ENABLE, 0);
    }
    unsigned long acc = work();
    __asm__ volatile("" : : "r"(acc));
    for (int i = 0; i < 3; i++)
        sys3(SYS_ioctl, fd[i], PERF_EVENT_IOC_DISABLE, 0);
    for (int i = 0; i < 3; i++) {
        if (sys3(SYS_read, fd[i], &v[i], sizeof(v[i])) != sizeof(v[i]))
            fail("pmu: read");
        sys3(SYS_close, fd[i], 0, 0);
        putu(name[i], v[i]);
    }
    if (v[0] == 0 || v[2] == 0)
        fail("pmu: zero count");
    if (v[1] < 4UL * LOOP_N)
        fail("pmu: instruction count below the loop");
}

#ifndef GUEST
/* Volatile so the checks are not constant-folded away. */
static volatile unsigned int va[8] = {1, 2, 3, 4, 5, 6, 7, 8};
static volatile unsigned int vb[8] = {100, 200, 300, 400, 500, 600, 700, 800};
static volatile unsigned int vc[8];

static void check_vec(void) {
    unsigned long vl;
    __asm__ volatile(
        "vsetvli %0, %4, e32, m1, ta, ma\n\t"
        "vle32.v v8, (%1)\n\t"
        "vle32.v v9, (%2)\n\t"
        "vadd.vv v10, v8, v9\n\t"
        "vse32.v v10, (%3)\n\t"
        : "=&r"(vl)
        : "r"(va), "r"(vb), "r"(vc), "r"(8UL)
        : "memory", "v8", "v9", "v10");
    if (vl < 1)
        fail("vec: vl 0");
    for (unsigned long i = 0; i < vl && i < 8; i++)
        if (vc[i] != va[i] + vb[i])
            fail("vec: vadd.vv");
    sys3(SYS_write, 1, "", 0);
    __asm__ volatile(
        "vsetvli %0, %2, e32, m1, ta, ma\n\t"
        "vle32.v v8, (%1)\n\t"
        "vmul.vx v11, v8, %3\n\t"
        "vse32.v v11, (%1)\n\t"
        : "=&r"(vl)
        : "r"(vc), "r"(8UL), "r"(3UL)
        : "memory", "v8", "v11");
    for (unsigned long i = 0; i < vl && i < 8; i++)
        if (vc[i] != (va[i] + vb[i]) * 3)
            fail("vec: vmul.vx after a syscall");
    putu("71s init: vec ok vl=", vl);
}
#endif

#define RERI_DIR "/sys/bus/platform/devices/3040000.ras/"

static unsigned long read_count(const char *path) {
    char buf[24];
    unsigned long v = 0;
    if (read_file(path, buf, sizeof(buf)) <= 0)
        fail("reri: read count");
    for (char *p = buf; *p >= '0' && *p <= '9'; p++)
        v = v * 10 + (*p - '0');
    return v;
}

/* The driver counts from its interrupt; a few reads cover the delivery. */
static void wait_count(const char *path, unsigned long want, const char *what) {
    for (int i = 0; i < 1000; i++)
        if (read_count(path) >= want)
            return;
    fail(what);
}

static void check_reri(void) {
    unsigned long ce = read_count(RERI_DIR "ce_count");
    unsigned long ue = read_count(RERI_DIR "ue_count");
    if (ce != 0 || ue != 0)
        fail("reri: errors before injection");
    write_file(RERI_DIR "inject", "0 0 ce", "reri: inject ce");
    wait_count(RERI_DIR "ce_count", 1, "reri: injected CE not handled");
    write_file(RERI_DIR "inject", "1 1 ued", "reri: inject ued");
    wait_count(RERI_DIR "ue_count", 1, "reri: injected UED not handled");
    putu("71s init: reri ce=", read_count(RERI_DIR "ce_count"));
    putu("71s init: reri ue=", read_count(RERI_DIR "ue_count"));
}

/* State 0 is WFI; state 1 is the DT's non-retentive state. */
static unsigned long idle_entries(void) {
    static char path[] = "/sys/devices/system/cpu/cpu0/cpuidle/state1/usage";
    char buf[24];
    unsigned long n = 0;
    for (char c = '0'; c <= '3'; c++) {
        path[27] = c;
        if (read_file(path, buf, sizeof(buf)) > 0)
            n += read_count(path);
    }
    return n;
}

static void check_cpuidle(void) {
    static const long ts[2] = {0, 5000000};
    unsigned long n = idle_entries();
    for (int i = 0; i < 10 && n == 0; i++) {
        syscall6(SYS_nanosleep, (long)ts, 0, 0, 0, 0, 0);
        n = idle_entries();
    }
    if (n == 0)
        fail("cpuidle: the non-retentive state was never entered");
    putu("71s init: cpuidle non-retentive entries=", n);
}

void _start(void) {
    puts_("71s init: start\n");
#ifndef GUEST
    check_vec();
    check_hotplug();
    check_cpuidle();
    check_pmu();
    check_reri();
#endif
    puts_("71s init: all checks passed\n");
    syscall6(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_POWER_OFF, 0, 0, 0);
    for (;;)
        ;
}
