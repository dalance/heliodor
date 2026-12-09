/* No error without a fault (boot_soc_harness with ECC_EN, RERI_EN, MAP_RAS,
 * one hart, no injection): a data sweep larger than the L2 with writes,
 * reads and flushes, fetches of many code lines, and Sv39 walks over many
 * pages. Afterwards every error record of the memory and hart banks is
 * invalid and both valid summaries show no valid record.
 *
 * A failed check prints the line, the value and the expected value on the
 * UART and writes tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;

#define RERI  0x03040000UL
#define MEMB  RERI
#define HARTB (RERI + 0x1000UL)
#define UART  0x10000000UL
#define SWEEP 0x80200000UL
#define SPAN  0x100000UL

#define MEM_RECS  3
#define HART_RECS 2
#define VSUM      0x10
#define REC(b, r) ((b) + 64 + 64 * (r))
#define ST        8

#define ROOT 0x80020000UL
#define L1T  0x80021000UL
#define L0T  0x80022000UL
#define PG   0x80100000UL
#define NPG  256

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 trap_exp, trap_cause, trap_tval;
volatile u64 rnmi_ack, rnmi_status, rnmi_addr, rnmi_cause, rnmi_epc, rnmi_cnt;

static int step;

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
static inline void flush(u64 a) { __asm__ volatile(".insn i 0x0f, 2, x0, 2(%0)" ::"r"(a) : "memory"); }
static inline void w64(u64 a, u64 v) { *(volatile u64 *)a = v; }
static inline u64 r64(u64 a) { return *(volatile u64 *)a; }

static void puthex(u64 v)
{
    for (int s = 60; s >= 0; s -= 4) {
        int d = (v >> s) & 15;
        *(volatile uint8_t *)UART = d < 10 ? '0' + d : 'a' + d - 10;
    }
    *(volatile uint8_t *)UART = '\n';
}

static void __attribute__((noreturn)) fail(u64 line, u64 got, u64 exp)
{
    puthex(line);
    puthex(got);
    puthex(exp);
    tohost = ((u64)step << 8) | 0xf0;
    for (;;)
        ;
}

#define CHECK(x, v)                                  \
    do {                                             \
        u64 _x = (x), _v = (v);                      \
        if (_x != _v)                                \
            fail(__LINE__, _x, _v);                  \
    } while (0)

static inline u64 vld(u64 va)
{
    u64 v;
    __asm__ volatile("csrs mstatus, %1\n\tld %0, 0(%2)\n\tcsrc mstatus, %1"
                     : "=&r"(v)
                     : "r"(0x20000UL), "r"(va)
                     : "memory");
    return v;
}

/* A run of distinct code lines to fetch. */
#define F8(n) \
    __attribute__((noinline, aligned(64))) u64 fn##n(u64 x) { return x + n; }
F8(1) F8(2) F8(3) F8(4) F8(5) F8(6) F8(7) F8(8)
F8(9) F8(10) F8(11) F8(12) F8(13) F8(14) F8(15) F8(16)

static void quiet(void)
{
    for (u64 r = 0; r < MEM_RECS; r++)
        CHECK(r64(REC(MEMB, r) + ST) & 1, 0);
    for (u64 r = 0; r < HART_RECS; r++)
        CHECK(r64(REC(HARTB, r) + ST) & 1, 0);
    CHECK(r64(MEMB + VSUM), 1);
    CHECK(r64(HARTB + VSUM), 1);
}

int main(void)
{
    quiet();

    step = 1;
    for (u64 a = SWEEP; a < SWEEP + SPAN; a += 8)
        w64(a, a ^ 0x5a5a);
    for (u64 a = SWEEP; a < SWEEP + SPAN; a += 8)
        CHECK(r64(a), a ^ 0x5a5a);
    for (u64 a = SWEEP; a < SWEEP + 0x8000; a += 64)
        flush(a);
    for (u64 a = SWEEP; a < SWEEP + 0x8000; a += 8)
        CHECK(r64(a), a ^ 0x5a5a);
    fence();
    quiet();

    step = 2;
    u64 (*const fns[16])(u64) = {fn1, fn2, fn3, fn4, fn5, fn6, fn7, fn8,
                                 fn9, fn10, fn11, fn12, fn13, fn14, fn15, fn16};
    for (u64 k = 0; k < 4; k++)
        for (u64 i = 0; i < 16; i++)
            CHECK(fns[i](k), k + i + 1);
    __asm__ volatile("fence.i" ::: "memory");
    for (u64 i = 0; i < 16; i++)
        CHECK(fns[i](0), i + 1);
    quiet();

    step = 3;
    for (u64 i = 0; i < 512; i++) {
        w64(ROOT + 8 * i, 0);
        w64(L1T + 8 * i, 0);
        w64(L0T + 8 * i, (((0x80000000UL >> 12) + i) << 10) | 0xcf);
    }
    w64(ROOT + 16, ((L1T >> 12) << 10) | 1);
    w64(L1T, ((L0T >> 12) << 10) | 1);
    for (u64 i = 0; i < NPG; i++)
        w64(PG + 4096 * i, 0x7000 + i);
    __asm__ volatile("csrc mstatus, %0\n\tcsrs mstatus, %1" ::"r"(0x1800UL), "r"(0x800UL));
    __asm__ volatile("csrw satp, %0\n\tsfence.vma" ::"r"((8UL << 60) | (ROOT >> 12)) : "memory");
    for (u64 k = 0; k < 2; k++)
        for (u64 i = 0; i < NPG; i++)
            CHECK(vld(PG + 4096 * i), 0x7000 + i);
    __asm__ volatile("csrw satp, zero\n\tsfence.vma" ::: "memory");
    quiet();

    tohost = 1;
    for (;;)
        ;
}
