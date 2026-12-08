/* Parity of the clean SRAM arrays (boot_soc_harness with ECC_EN, RERI_EN,
 * MAP_RAS, one hart). A store of a | sel to ECC_INJ (the harness's
 * ECC_INJ_PA) makes the next write of the target in the selected array
 * store a wrong parity bit: sel 1 the L1I dword at PA a, 2 the STLB entry
 * of the page at VA a, 4 the L2 dword at PA a.
 *
 *   1 L1I: a fetch of the corrupted dword misses, the line is fetched
 *     again and hart record 0 holds a CE (ec 3, tt 6, the line's PA)
 *   2 STLB: a walk that finds the corrupted entry walks memory again and
 *     hart record 0 holds a CE (ec 9, tt 6, no address); a second walk of
 *     the page may find it before the test evicts the page from the DTLB
 *   3 L2, read by the dcache: the line is read from DRAM again and memory
 *     record 0 holds a CE (ec 3, tt 4, the line's PA), at the latest when
 *     the line is read again after its eviction from the L1D
 *   4 L2, read by the icache: the same; the L2 line is rewritten, so a
 *     second read finds no error
 *
 * A failed check prints the line, the value and the expected value on the
 * UART and writes tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;

#define RERI    0x03040000UL
#define MEMB    RERI
#define HARTB   (RERI + 0x1000UL)
#define UART    0x10000000UL
#define ECC_INJ 0x80018000UL
#define SWEEP   0x80200000UL

#define REC(b, r) ((b) + 64 + 64 * (r))
#define CTL  0
#define ST   8
#define ADDR 16

#define V       1UL
#define CE      2UL
#define TT(x)   ((u64)(x) << 8)
#define SPA     (1UL << 12)
#define EC(x)   ((u64)(x) << 24)
/* status_i: v, the classes, mo, tt, ait and ec */
#define ST_MASK 0xff00374fUL

#define INJ_L1I  1UL
#define INJ_STLB 2UL
#define INJ_L2   4UL

/* Sv39 tables: ROOT[2] -> L1, L1[0] -> L0, L0 maps the 2 MiB at
 * 0x80000000 with 4 KiB RWXAD pages. */
#define ROOT 0x80020000UL
#define L1T  0x80021000UL
#define L0T  0x80022000UL
#define PG   0x80100000UL
#define NPG  80

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 trap_exp, trap_cause, trap_tval;
volatile u64 rnmi_ack, rnmi_status, rnmi_addr, rnmi_cause, rnmi_epc, rnmi_cnt;

static int step;

static volatile u64 l2d[8] __attribute__((aligned(64)));

__attribute__((noinline, aligned(64))) u64 ecc_f(void) { return 0xf00d; }
__attribute__((noinline, aligned(64))) u64 ecc_g(void) { return 0xbeef; }

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
static inline void fence_i(void) { __asm__ volatile("fence.i" ::: "memory"); }
/* cbo.flush: the line leaves every cache for DRAM */
static inline void flush(u64 a) { __asm__ volatile(".insn i 0x0f, 2, x0, 2(%0)" ::"r"(a) : "memory"); }
static inline void w64(u64 a, u64 v) { *(volatile u64 *)a = v; }
static inline u64 r64(u64 a) { return *(volatile u64 *)a; }
static inline void w32(u64 a, uint32_t v) { *(volatile uint32_t *)a = v; }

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

static void inject(u64 a, u64 sel)
{
    fence();
    w64(ECC_INJ, a | sel);
    fence();
}

/* Checks a record's report and invalidates it (srdp and sinv). */
static void expect(u64 rec, u64 st, u64 addr)
{
    CHECK(r64(rec + ST) & ST_MASK, st);
    if (st & SPA)
        CHECK(r64(rec + ADDR), addr);
    w32(rec + CTL + 4, 0x30000);
    CHECK(r64(rec + ST) & V, 0);
}

static void no_report(u64 rec) { CHECK(r64(rec + ST) & V, 0); }

/* A load through the Sv39 tables (MPRV with MPP = S). */
static inline u64 vld(u64 va)
{
    u64 v;
    __asm__ volatile("csrs mstatus, %1\n\tld %0, 0(%2)\n\tcsrc mstatus, %1"
                     : "=&r"(v)
                     : "r"(0x20000UL), "r"(va)
                     : "memory");
    return v;
}

int main(void)
{
    u64 (*volatile fp)(void);

    /* 1 */
    step = 1;
    u64 fa = (u64)ecc_f;
    inject(fa, INJ_L1I);
    fence_i();
    fp = ecc_f;
    CHECK(fp(), 0xf00d);
    expect(REC(HARTB, 0), V | CE | TT(6) | SPA | EC(3), fa & ~63UL);
    CHECK(fp(), 0xf00d);
    no_report(REC(HARTB, 0));

    /* 2 */
    step = 2;
    for (u64 i = 0; i < 512; i++) {
        w64(ROOT + 8 * i, 0);
        w64(L1T + 8 * i, 0);
        w64(L0T + 8 * i, (((0x80000000UL >> 12) + i) << 10) | 0xcf);
    }
    w64(ROOT + 16, ((L1T >> 12) << 10) | 1);
    w64(L1T, ((L0T >> 12) << 10) | 1);
    for (u64 i = 0; i <= NPG; i++)
        w64(PG + 4096 * i, 0x5000 + i);
    __asm__ volatile("csrc mstatus, %0\n\tcsrs mstatus, %1" ::"r"(0x1800UL), "r"(0x800UL));
    __asm__ volatile("csrw satp, %0\n\tsfence.vma" ::"r"((8UL << 60) | (ROOT >> 12)) : "memory");
    inject(PG, INJ_STLB);
    CHECK(vld(PG), 0x5000);
    /* the DTLB replaces round-robin: NPG other pages evict PG */
    for (u64 i = 1; i <= NPG; i++)
        CHECK(vld(PG + 4096 * i), 0x5000 + i);
    CHECK(vld(PG), 0x5000);
    expect(REC(HARTB, 0), V | CE | TT(6) | EC(9), 0);
    for (u64 i = 1; i <= NPG; i++)
        CHECK(vld(PG + 4096 * i), 0x5000 + i);
    CHECK(vld(PG), 0x5000);
    no_report(REC(HARTB, 0));
    __asm__ volatile("csrw satp, zero\n\tsfence.vma" ::: "memory");

    /* 3 */
    step = 3;
    u64 la = (u64)&l2d[0];
    for (u64 i = 0; i < 8; i++)
        l2d[i] = 0x1111 * (i + 1);
    flush(la);
    inject(la, INJ_L2);
    CHECK(l2d[3], 0x4444);
    /* 64 KiB of other lines evict it from the 32 KiB L1D, not from the L2 */
    for (u64 a = SWEEP; a < SWEEP + 0x10000; a += 64)
        (void)r64(a);
    CHECK(l2d[3], 0x4444);
    CHECK(l2d[0], 0x1111);
    expect(REC(MEMB, 0), V | CE | TT(4) | SPA | EC(3), la);

    /* 4 */
    step = 4;
    u64 ga = (u64)ecc_g;
    flush(ga);
    inject(ga, INJ_L2);
    CHECK(r64(ga) != 0, 1);
    fence_i();
    fp = ecc_g;
    CHECK(fp(), 0xbeef);
    expect(REC(MEMB, 0), V | CE | TT(4) | SPA | EC(3), ga & ~63UL);
    fence_i();
    CHECK(fp(), 0xbeef);
    no_report(REC(MEMB, 0));
    no_report(REC(HARTB, 0));

    tohost = 1;
    for (;;)
        ;
}
