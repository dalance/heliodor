/* SECDED of the L2 tag words (boot_soc_harness with ECC_EN, RERI_EN,
 * RNMI_EN, MAP_RAS, one hart). A store of a | INJ_T | mode to ECC_INJ (the
 * harness's ECC_INJ_PA) makes the next action that leaves the L2 line at
 * PA a valid store its tag word with bits flipped: tag bit 0, or with DIR
 * the own bit, and with DBL also the bit next to it.
 *
 * Each step writes a line, flushes it to DRAM, injects, reads it (the
 * install stores the bad word) and flushes it again (the lookup finds the
 * word at the latest), then reads it back.
 *
 *   1 a tag bit: corrected, memory record 0 holds a CE (ec 5, tt 6, the
 *     line's PA, info the set and way)
 *   2 the own bit: corrected, a CE with ec 7
 *   3 two tag bits: the way is invalidated and the record holds a UEC
 *     (ec 7, no address), signalled with uecs = 2 as an RNMI of hart 0
 *   4 two directory bits: the same
 *
 * After each step no further report arrives. A failed check prints the
 * line, the value and the expected value on the UART and writes
 * tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;

#define RERI    0x03040000UL
#define MEMB    RERI
#define HARTB   (RERI + 0x1000UL)
#define UART    0x10000000UL
#define ECC_INJ 0x80018000UL

#define REC(b, r) ((b) + 64 + 64 * (r))
#define CTL  0
#define ST   8
#define ADDR 16
#define INFO 24

#define ELSE    1UL
#define UECS(x) ((u64)(x) << 6)

#define V       1UL
#define CE      2UL
#define UEC     8UL
#define TT(x)   ((u64)(x) << 8)
#define IV      (1UL << 11)
#define SPA     (1UL << 12)
#define EC(x)   ((u64)(x) << 24)
/* status_i: v, the classes, mo, tt, iv, ait and ec */
#define ST_MASK 0xff003f4fUL

#define INJ_T (1UL << 63)
#define DBL   0x08UL
#define DIR   0x10UL

#define csrs(csr, v) __asm__ volatile("csrs %0, %1" ::"i"(csr), "r"(v))
#define csrc(csr, v) __asm__ volatile("csrc %0, %1" ::"i"(csr), "r"(v))

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 trap_exp, trap_cause, trap_tval;
volatile u64 rnmi_ack, rnmi_status, rnmi_addr, rnmi_cause, rnmi_epc, rnmi_cnt;

static int step;

static volatile u64 lines[4][8] __attribute__((aligned(64)));

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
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

static void run(volatile u64 *ln, u64 mode)
{
    u64 la = (u64)ln;
    for (u64 i = 0; i < 8; i++)
        ln[i] = ((u64)step << 8) + i;
    flush(la);
    fence();
    w64(ECC_INJ, la | INJ_T | mode);
    fence();
    CHECK(ln[3], ((u64)step << 8) + 3);
    flush(la);
    fence();
    for (u64 i = 0; i < 8; i++)
        CHECK(ln[i], ((u64)step << 8) + i);
}

static void corrected(int s, u64 mode, u64 ec)
{
    step = s;
    volatile u64 *ln = lines[s - 1];
    u64 rec = REC(MEMB, 0);
    run(ln, mode);
    CHECK(r64(rec + ST) & ST_MASK, V | CE | TT(6) | IV | SPA | EC(ec));
    CHECK(r64(rec + ADDR), (u64)ln);
    CHECK(r64(rec + INFO) >> 2, ((u64)ln >> 6) & 0x7ff);
    w32(rec + CTL + 4, 0x30000);
    CHECK(r64(rec + ST) & V, 0);
}

static void uncorrectable(int s, u64 mode)
{
    step = s;
    volatile u64 *ln = lines[s - 1];
    u64 rec = REC(MEMB, 0);
    u64 n = rnmi_cnt;
    w64(rec + CTL, ELSE | UECS(2));
    rnmi_ack = rec;
    run(ln, mode | DBL);
    for (int i = 0; i < 10000 && rnmi_cnt == n; i++)
        ;
    CHECK(rnmi_cnt, n + 1);
    CHECK(rnmi_cause, 1UL << 63);
    CHECK(rnmi_status & ST_MASK, V | UEC | TT(6) | IV | EC(7));
    CHECK(r64(rec + ST) & V, 0);
    rnmi_ack = 0;
    w64(rec + CTL, ELSE);
}

int main(void)
{
    /* Smdbltrp: leave MDT; Smrnmi: take RNMIs */
    csrc(0x300, 1UL << 42);
    csrs(0x744, 8);

    corrected(1, 0, 5);
    corrected(2, DIR, 7);
    uncorrectable(3, 0);
    uncorrectable(4, DIR);

    step = 5;
    for (int s = 0; s < 4; s++)
        for (u64 i = 0; i < 8; i++)
            CHECK(lines[s][i], ((u64)(s + 1) << 8) + i);
    CHECK(r64(REC(MEMB, 0) + ST) & V, 0);
    CHECK(r64(REC(HARTB, 0) + ST) & V, 0);
    CHECK(rnmi_cnt, 2);

    tohost = 1;
    for (;;)
        ;
}
