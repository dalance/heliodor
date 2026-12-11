/* /init for the heliodor IOMMU + DMA boot: no libc, raw syscalls only.
 *
 * The kernel starts dmatest at boot (dmatest.run=1 on the command line).
 * dmatest.wait=1 does not always hold back /init: the wait returns at once
 * if the test threads have not been scheduled yet, as on one hart. So this
 * polls the kernel log until every channel has reported its summary, then
 * powers off only if the IOMMU probed, the DMA engine is attached to an
 * IOMMU DMA domain, and every summary has tests run and 0 failures.
 * Otherwise it reboots: the DTB's syscon-reboot then writes a failure code
 * to the harness's tohost.
 */

#define SYS_write   64
#define SYS_nanosleep 101
#define SYS_syslog  116
#define SYS_reboot  142

#define SYSLOG_ACTION_READ_ALL 3

#define LINUX_REBOOT_MAGIC1        0xfee1dead
#define LINUX_REBOOT_MAGIC2        672274793
#define LINUX_REBOOT_CMD_POWER_OFF 0x4321fedc
#define LINUX_REBOOT_CMD_RESTART   0x01234567

/* Both channels of the DMA engine run one dmatest thread each. */
#define DMATEST_CHANNELS 2

static long syscall3(long num, long a0, long a1, long a2) {
    register long _a0 __asm__("a0") = a0;
    register long _a1 __asm__("a1") = a1;
    register long _a2 __asm__("a2") = a2;
    register long _num __asm__("a7") = num;
    __asm__ volatile("ecall"
                     : "+r"(_a0)
                     : "r"(_a1), "r"(_a2), "r"(_num)
                     : "memory");
    return _a0;
}

static long syscall4(long num, long a0, long a1, long a2, long a3) {
    register long _a0 __asm__("a0") = a0;
    register long _a1 __asm__("a1") = a1;
    register long _a2 __asm__("a2") = a2;
    register long _a3 __asm__("a3") = a3;
    register long _num __asm__("a7") = num;
    __asm__ volatile("ecall"
                     : "+r"(_a0)
                     : "r"(_a1), "r"(_a2), "r"(_a3), "r"(_num)
                     : "memory");
    return _a0;
}

static char logbuf[1 << 17];

/* Kept as a loop: gcc would turn it into a call to strlen, which -nostdlib lacks. */
__attribute__((optimize("no-tree-loop-distribute-patterns")))
static long slen(const char *s) {
    long n = 0;
    while (s[n])
        n++;
    return n;
}

static void puts1(const char *s) {
    syscall3(SYS_write, 1, (long)s, slen(s));
}

/* The first match of pat in [p, end), or 0. */
static const char *find(const char *p, const char *end, const char *pat) {
    long n = slen(pat);
    for (; p + n <= end; p++) {
        long i = 0;
        while (i < n && p[i] == pat[i])
            i++;
        if (i == n)
            return p;
    }
    return 0;
}

static const char *line_end(const char *p, const char *end) {
    while (p < end && *p != '\n')
        p++;
    return p;
}

static long number(const char *p, const char *end, const char **next) {
    long v = -1;
    while (p < end && *p == ' ')
        p++;
    if (p < end && *p >= '0' && *p <= '9')
        v = 0;
    while (p < end && *p >= '0' && *p <= '9')
        v = v * 10 + (*p++ - '0');
    *next = p;
    return v;
}

static void sleep_ms(long ms) {
    long ts[2] = {0, ms * 1000000};
    syscall3(SYS_nanosleep, (long)ts, 0, 0);
}

static const char *read_log(void) {
    long n = syscall3(SYS_syslog, SYSLOG_ACTION_READ_ALL, (long)logbuf, sizeof(logbuf));
    return logbuf + (n > 0 ? n : 0);
}

static int count(const char *p, const char *end, const char *pat) {
    int c = 0;
    while ((p = find(p, end, pat)) != 0) {
        c++;
        p++;
    }
    return c;
}

void _start(void) {
    const char *end = read_log();
    int ok = 1;
    int summaries = 0;

    while (count(logbuf, end, "summary ") < DMATEST_CHANNELS) {
        sleep_ms(2);
        end = read_log();
    }

    if (!find(logbuf, end, "riscv,iommu") || !find(logbuf, end, "using wire-signaled interrupts")) {
        puts1("dmatest-init: riscv-iommu did not probe\n");
        ok = 0;
    }
    if (!find(logbuf, end, "Adding to iommu group") || !find(logbuf, end, "IOMMU DMA domain")) {
        puts1("dmatest-init: DMA engine not in an IOMMU DMA domain\n");
        ok = 0;
    }

    /* "...: summary <tests> tests, <failures> failures <iops> iops <rate> KB/s (<ret>)" */
    for (const char *p = logbuf; (p = find(p, end, "summary ")) != 0;) {
        const char *le = line_end(p, end);
        const char *q;
        long tests = number(p + 8, le, &q);
        long fails = -1;
        if (find(q, le, " tests,") == q)
            fails = number(q + 7, le, &q);
        if (tests <= 0 || fails != 0 || !find(q, le, "(0)"))
            ok = 0;
        summaries++;
        p = le;
    }
    if (summaries != DMATEST_CHANNELS) {
        puts1("dmatest-init: wrong number of dmatest summaries\n");
        ok = 0;
    }

    if (!ok) {
        puts1("dmatest-init: FAIL\n");
        syscall4(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
                 LINUX_REBOOT_CMD_RESTART, 0);
        for (;;)
            ;
    }

    puts1("dmatest-init: PASS\n");
    syscall4(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
             LINUX_REBOOT_CMD_POWER_OFF, 0);
    for (;;)
        ;
}
