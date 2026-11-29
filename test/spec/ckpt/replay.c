/*
 * Machine-mode replay of one checkpoint (see mkimage.py): run the user
 * process from the start registers in U-mode under the checkpoint's Sv39
 * page table, answer its ecalls from the syscall records, stop it after the
 * window's instruction count with an icount trigger and compare the
 * registers with the end registers. Exits through tohost: 0 when they match.
 *
 * Built with NO_TRIG (heliodor, whose icount trigger narrows retirement) it
 * arms no trigger and prints nothing: the harness counts the user-mode
 * instructions and ends the run, and tohost is written only on a failure.
 */
#include <stdint.h>

typedef uint64_t u64;

struct image {
    u64 magic, satp, len, nsys, sys, ncopy, copy, start, end;
};

struct sysrec {
    u64 nr;
    int64_t ret;
    u64 icount;
};

struct copy {
    u64 sys, src, dst, len;
};

/* x0 holds the pc while the process is stopped. */
u64 frame[65];

extern const struct image image;

volatile u64 tohost __attribute__((section(".tohost"), aligned(64)));
volatile u64 fromhost __attribute__((section(".tohost"), aligned(64)));

#define CSRR(c) ({ u64 v_; __asm__ volatile("csrr %0, " #c : "=r"(v_)); v_; })
#define CSRW(c, v) __asm__ volatile("csrw " #c ", %0" ::"r"((u64)(v)))

#define ICOUNT_MAX 0x3fff
#define CAUSE_BREAKPOINT 3
#define CAUSE_USER_ECALL 8

static u64 left, nsys, ncopy;

static void putch(char c)
{
#ifdef NO_TRIG
    return;
#endif
    while (tohost) {
    }
    tohost = 1ULL << 56 | 1ULL << 48 | (uint8_t)c;
}

static void puts_(const char *s)
{
    while (*s) {
        putch(*s++);
    }
}

static void puthex(u64 v)
{
    puts_("0x");
    for (int i = 60; i >= 0; i -= 4) {
        putch("0123456789abcdef"[(v >> i) & 15]);
    }
}

static void __attribute__((noreturn)) finish(u64 code)
{
    while (tohost) {
    }
    tohost = code << 1 | 1;
    for (;;) {
    }
}

static void __attribute__((noreturn)) fail(const char *what, u64 a, u64 b)
{
    puts_("replay: ");
    puts_(what);
    putch(' ');
    puthex(a);
    putch(' ');
    puthex(b);
    putch('\n');
    finish(1);
}

/* Counts user-mode instructions only, so the traps do not disturb it. */
static void arm(void)
{
#ifdef NO_TRIG
    return;
#endif
    u64 n = left < ICOUNT_MAX ? left : ICOUNT_MAX;
    left -= n;
    CSRW(tselect, 0);
    CSRW(tdata1, 3ULL << 60 | n << 10 | 1ULL << 6);
}

static void check(void)
{
    const u64 *e = (const u64 *)image.end;
    u64 bad = 0;
    frame[0] = CSRR(mepc);
    for (int i = 0; i < 65; i++) {
        if (frame[i] != e[i]) {
            puts_("replay: reg ");
            puthex(i);
            puts_(" got ");
            puthex(frame[i]);
            puts_(" want ");
            puthex(e[i]);
            putch('\n');
            bad++;
        }
    }
    if (nsys != image.nsys) {
        fail("syscalls replayed / recorded", nsys, image.nsys);
    }
    finish(bad ? 2 : 0);
}

static void syscall(void)
{
    const struct sysrec *s = (const struct sysrec *)image.sys + nsys;
    if (nsys == image.nsys) {
        fail("syscall past the record", frame[17], nsys);
    }
    if (frame[17] != s->nr) {
        fail("syscall number / recorded", frame[17], s->nr);
    }
    const struct copy *c = (const struct copy *)image.copy;
    for (; ncopy < image.ncopy && c[ncopy].sys == nsys; ncopy++) {
        const uint8_t *src = (const uint8_t *)c[ncopy].src;
        uint8_t *dst = (uint8_t *)c[ncopy].dst;
        for (u64 i = 0; i < c[ncopy].len; i++) {
            dst[i] = src[i];
        }
    }
    frame[10] = (u64)s->ret;
    CSRW(mepc, CSRR(mepc) + 4);
    nsys++;
}

void trap(u64 *f)
{
    u64 cause = CSRR(mcause);
    if (cause == CAUSE_USER_ECALL) {
        syscall();
    } else if (cause == CAUSE_BREAKPOINT && CSRR(tdata1) >> 60 == 3) {
        if (left == 0) {
            check();
        }
        arm();
    } else {
        fail("trap cause / pc", cause, CSRR(mepc));
    }
    (void)f;
}

void boot(void)
{
    if (image.magic != 0x74706b6370736568ULL) {
        fail("bad image magic", image.magic, 0);
    }
    CSRW(pmpaddr0, ~0ULL >> 10);
    CSRW(pmpcfg0, 0x1f);
    CSRW(mcounteren, 7);
    CSRW(scounteren, 7);
    CSRW(satp, image.satp);
    __asm__ volatile("sfence.vma");
    const u64 *s = (const u64 *)image.start;
    for (int i = 0; i < 65; i++) {
        frame[i] = s[i];
    }
    CSRW(mepc, s[0]);
    /* MPP = U, MPIE = 0; FS stays dirty. */
    __asm__ volatile("csrc mstatus, %0" ::"r"(3ULL << 11 | 1ULL << 7));
    left = image.len;
    arm();
}
