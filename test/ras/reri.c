/* RERI error banks, one hart (boot_soc_harness with RERI_EN, MAP_RAS, a
 * 2 MiB DRAM slave behind the 4 MiB DRAM region, the external MMIO slave
 * model; with or without RNMI_EN, which the program detects).
 *
 *   1 the bank headers and the records' reset values; 4-byte reads; an
 *     unimplemented bank page reads 0
 *   2 control_i and status_i WARL: srdp sets rdip, v and rdip are not
 *     written, the other registers hold any value
 *   3 a CE injected through eid with ces = 1: APLIC source 17; status_i
 *     and addr_info_i are not written while v is 1; sinv invalidates
 *   4 a UED injected with ueds = 2: an RNMI (without Smrnmi, source 18)
 *   5 a UEC injected into the memory bank with uecs = 3 (source 18), and
 *     with uecs = 2 (an RNMI of hart 0, or source 18)
 *   6 eid counts down and 0 cancels it; an injection into a valid record
 *     and one with else = 0 do not signal
 *   7 the external MMIO port (memory bank record 2): a read error (UED,
 *     load access fault), a second one sets mo, a write error (UEC)
 *     overwrites, a later UED does not; sinv needs rdip; a write error
 *     raises an RNMI (or source 18) and a read error source 17
 *   8 the DRAM port (memory bank record 1): a cacheable load from the
 *     slave-less DRAM (UED, load access fault), then an NC store there
 *     (UEC, DECERR), signalled on source 17
 *
 * COSIM builds the steps spike can follow: no APLIC or IMSIC (spike does
 * not see the APLIC's MSIs) and no bus errors (spike's memory has none).
 *
 * A failed check prints the line, the value and the expected value on the
 * UART and writes tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;
typedef uint32_t u32;

#define RERI    0x03040000UL
#define MEMB    RERI
#define HARTB   (RERI + 0x1000UL)
#define MEM_RECS  3
#define HART_RECS 2
#define APLIC_M 0x0C000000UL
#define UART    0x10000000UL
#define EXT     0x40000000UL
#define HOLE    0x80300000UL

#define REC(b, r) ((b) + 64 + 64 * (r))
#define CTL  0
#define ST   8
#define ADDR 16
#define INFO 24
#define SUPP 32
#define TS   40

#define ELSE    1UL
#define CECE    2UL
#define CES(x)  ((u64)(x) << 2)
#define UEDS(x) ((u64)(x) << 4)
#define UECS(x) ((u64)(x) << 6)
#define EID(x)  ((u64)(x) << 32)

#define V       1UL
#define CE      2UL
#define UED     4UL
#define UEC     8UL
#define PRI(x)  ((u64)(x) << 4)
#define MO      0x40UL
#define C       0x80UL
#define TT(x)   ((u64)(x) << 8)
#define IV      (1UL << 11)
#define SPA     (1UL << 12)
#define TSV     (1UL << 17)
#define RDIP    (1UL << 23)
#define EC(x)   ((u64)(x) << 24)

#define LO_SRC 17
#define HI_SRC 18

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c

#define csrw(csr, v) __asm__ volatile("csrw %0, %1" ::"i"(csr), "r"(v))
#define csrr(csr) ({ u64 _v; __asm__ volatile("csrr %0, %1" : "=r"(_v) : "i"(csr)); _v; })
#define csrs(csr, v) __asm__ volatile("csrs %0, %1" ::"i"(csr), "r"(v))
#define csrc(csr, v) __asm__ volatile("csrc %0, %1" ::"i"(csr), "r"(v))

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 trap_exp, trap_cause, trap_tval;
volatile u64 rnmi_ack, rnmi_status, rnmi_addr, rnmi_cause, rnmi_epc, rnmi_cnt;

void nc_store(u64 pa, u64 v);

static int step;
static int rnmi;
static u64 rnmi_exp; /* RNMIs taken so far: the signal may arrive before its check */

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
static inline void w64(u64 a, u64 v) { *(volatile u64 *)a = v; }
static inline u64 r64(u64 a) { return *(volatile u64 *)a; }
static inline void w32(u64 a, u32 v) { *(volatile u32 *)a = v; }
static inline u32 r32(u64 a) { return *(volatile u32 *)a; }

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

static void delay(int n)
{
    for (volatile int i = 0; i < n; i++)
        ;
}

/* Sets rdip and clears v of a record (control_i bits 49 and 48 through
 * the upper word, which leaves the signalling selects alone). */
static void ack(u64 rec) { w32(rec + CTL + 4, 0x30000); }

static void wait_v(u64 rec)
{
    for (int i = 0; i < 10000; i++)
        if (r64(rec + ST) & V)
            return;
    fail(__LINE__, r64(rec + ST), V);
}

#ifndef COSIM
/* APLIC source s, rising edge, to hart 0's M file as identity s. */
static void aplic_src(u64 s)
{
    w32(APLIC_M + 4 * s, 4);
    w32(APLIC_M + 0x3000 + 4 * s, s);
    w32(APLIC_M + 0x1edc, s);
}

static u64 wait_ei(void)
{
    u64 v = 0;
    for (int i = 0; i < 10000 && !v; i++)
        v = csrr(CSR_MTOPEI);
    csrw(CSR_MTOPEI, 0);
    return v >> 16;
}

static void no_ei(void)
{
    delay(200);
    CHECK(csrr(CSR_MTOPEI), 0);
}
#endif

/* Waits for the RNMI handler's entry for rec (rnmi_ack), then checks it. */
static void wait_rnmi(u64 rec, u64 cnt)
{
    for (int i = 0; i < 10000 && rnmi_cnt != cnt; i++)
        ;
    CHECK(rnmi_cnt, cnt);
    CHECK(rnmi_cause, 1UL << 63);
    CHECK(r64(rec + ST) & V, 0);
}

/* The high-priority signal of a record: an RNMI, or without Smrnmi
 * source 18. Returns the record's status_i at the signal. */
static u64 expect_hi(u64 rec)
{
    if (rnmi) {
        wait_rnmi(rec, ++rnmi_exp);
        return rnmi_status;
    }
#ifndef COSIM
    wait_v(rec);
    u64 s = r64(rec + ST);
    CHECK(wait_ei(), HI_SRC);
    ack(rec);
    return s;
#else
    fail(__LINE__, 0, 1);
#endif
}

static u64 load_fault(u64 a)
{
    trap_exp = 1;
    (void)r64(a);
    CHECK(trap_exp, 0);
    CHECK(trap_cause, 5);
    CHECK(trap_tval, a);
    return 0;
}

static void check_reset(u64 b, u64 recs, u64 inst)
{
    CHECK(r64(b), 0);
    CHECK(r64(b + 8), (1UL << 56) | (recs << 16) | inst);
    CHECK(r32(b + 8), (recs << 16) | inst);
    CHECK(r32(b + 12), 1UL << 24);
    CHECK(r64(b + 16), 1);
    for (u64 o = 24; o < 64; o += 8)
        CHECK(r64(b + o), 0);
    for (u64 r = 0; r < recs; r++) {
        CHECK(r64(REC(b, r) + CTL), ELSE);
        for (u64 o = 8; o < 64; o += 8)
            CHECK(r64(REC(b, r) + o), 0);
    }
    CHECK(r64(REC(b, recs)), 0);
    CHECK(r64(b + 0xff8), 0);
}

int main(void)
{
    /* Smrnmi: mnstatus reads or traps */
    trap_exp = 1;
    (void)csrr(0x744);
    rnmi = trap_exp == 1;
    trap_exp = 0;
    if (rnmi) {
        csrc(0x300, 1UL << 42);
        csrs(0x744, 8);
    }
#ifndef COSIM
    csrw(CSR_MISELECT, 0x70);
    csrw(CSR_MIREG, 1);
    csrw(CSR_MISELECT, 0x72);
    csrw(CSR_MIREG, 0);
    csrw(CSR_MISELECT, 0xc0);
    csrw(CSR_MIREG, (1UL << LO_SRC) | (1UL << HI_SRC));
    aplic_src(LO_SRC);
    aplic_src(HI_SRC);
    w32(APLIC_M, 0x100);
#endif

    /* 1 */
    step = 1;
    check_reset(MEMB, MEM_RECS, 0);
    check_reset(HARTB, HART_RECS, 1);
    CHECK(r64(RERI + 0x2008), 0);

    /* 2 */
    step = 2;
    u64 r = REC(HARTB, 1);
    w64(r + CTL, 0xffff0000ffffffffUL);
    CHECK(r64(r + CTL), 0xff);
    CHECK(r64(r + ST), RDIP);
    w64(r + ST, ~0UL);
    CHECK(r64(r + ST), 0xffff0000ffb3fffeUL);
    w64(r + ST, 0);
    CHECK(r64(r + ST), RDIP);
    for (u64 o = ADDR; o <= TS; o += 8) {
        w64(r + o, ~0UL);
        CHECK(r64(r + o), ~0UL);
        w64(r + o, 0);
    }
    w32(r + CTL, 0x15);
    CHECK(r64(r + CTL), 0x15);
    w64(r + CTL, ELSE);
    CHECK(r64(r + CTL), ELSE);

    /* 3 */
    step = 3;
    r = REC(HARTB, 0);
    u64 st = CE | PRI(2) | IV | SPA | EC(0x81);
    w64(r + ADDR, 0x1234);
    w64(r + INFO, 0x55);
    w64(r + ST, st);
    w64(r + CTL, ELSE | CES(1) | EID(20));
    wait_v(r);
    CHECK(r64(r + ST), st | V | RDIP);
    CHECK(r64(HARTB + 16), 3);
#ifndef COSIM
    CHECK(wait_ei(), LO_SRC);
#endif
    w64(r + ST, 0);
    w64(r + ADDR, 0);
    CHECK(r64(r + ST), st | V | RDIP);
    CHECK(r64(r + ADDR), 0x1234);
    w32(r + CTL + 4, 0x10000);
    CHECK(r64(r + ST), st | RDIP);
    CHECK(r64(HARTB + 16), 1);
#ifndef COSIM
    no_ei();
#endif

    /* 4 */
    step = 4;
    r = REC(HARTB, 1);
    rnmi_ack = r;
    w64(r + ST, UED | EC(0x82));
    w64(r + CTL, ELSE | UEDS(2) | EID(10));
    CHECK(expect_hi(r), V | UED | EC(0x82) | RDIP);

    /* 5 */
    step = 5;
    r = REC(MEMB, 0);
    rnmi_ack = r;
#ifndef COSIM
    w64(r + ST, UEC | C | EC(0x83));
    w64(r + CTL, ELSE | UECS(3) | EID(5));
    wait_v(r);
    CHECK(wait_ei(), HI_SRC);
    CHECK(r64(r + ST), V | UEC | C | EC(0x83) | RDIP);
    ack(r);
#endif
    w64(r + ST, UEC | EC(0x84));
    w64(r + CTL, ELSE | UECS(2) | EID(5));
    CHECK(expect_hi(r), V | UEC | EC(0x84) | RDIP);
    w64(r + CTL, ELSE);

    /* 6 */
    step = 6;
    r = REC(HARTB, 0);
    w64(r + ST, CE);
    w64(r + CTL, ELSE | EID(1000));
    u64 e = r64(r + CTL) >> 32;
    if (e == 0 || e >= 1000)
        fail(__LINE__, e, 999);
    w64(r + CTL, ELSE);
    delay(500);
    CHECK(r64(r + ST), CE | RDIP);
    w64(r + CTL, ELSE | EID(3));
    wait_v(r);
    w64(r + CTL, ELSE | CES(1) | EID(3));
    delay(200);
    CHECK(r64(r + ST), CE | V | RDIP);
#ifndef COSIM
    no_ei();
#endif
    ack(r);
    w64(r + CTL, CES(1) | EID(3));
    wait_v(r);
#ifndef COSIM
    no_ei();
#endif
    ack(r);
    w64(r + CTL, ELSE);

#ifndef COSIM
    /* 7 */
    step = 7;
    r = REC(MEMB, 2);
    u64 rd = TT(4) | IV | SPA | TSV | EC(22);
    load_fault(EXT + 0xf00);
    CHECK(r64(r + ST), V | UED | rd | RDIP);
    CHECK(r64(r + ADDR), EXT + 0xf00);
    CHECK(r64(r + INFO), 2);
    u64 ts = r64(r + TS);
    if (ts == 0)
        fail(__LINE__, ts, 1);
    load_fault(EXT + 0xf08);
    CHECK(r64(r + ST), V | UED | MO | rd);
    CHECK(r64(r + ADDR), EXT + 0xf00);
    CHECK(r64(r + TS), ts);
    w64(EXT + 0xe00, 1);
    fence();
    for (int i = 0; i < 1000 && !(r64(r + ST) & UEC); i++)
        ;
    u64 wr = TT(5) | IV | SPA | TSV | EC(22);
    CHECK(r64(r + ST), V | UED | UEC | wr);
    CHECK(r64(r + ADDR), EXT + 0xe00);
    CHECK(r64(r + INFO), 2);
    load_fault(EXT + 0xf10);
    CHECK(r64(r + ST), V | UED | UEC | wr);
    CHECK(r64(r + ADDR), EXT + 0xe00);
    w32(r + CTL + 4, 0x10000);
    CHECK(r64(r + ST), V | UED | UEC | wr);
    ack(r);
    CHECK(r64(r + ST), UED | UEC | wr | RDIP);
    no_ei();
    rnmi_ack = r;
    w64(r + CTL, ELSE | UECS(2));
    w64(EXT + 0xe08, 1);
    fence();
    st = expect_hi(r);
    CHECK(st, V | UEC | wr | RDIP);
    if (rnmi)
        CHECK(rnmi_addr, EXT + 0xe08);
    w64(r + CTL, ELSE | UEDS(1));
    load_fault(EXT + 0xf18);
    CHECK(wait_ei(), LO_SRC);
    CHECK(r64(r + ST), V | UED | rd | RDIP);
    CHECK(r64(r + ADDR), EXT + 0xf18);
    ack(r);

    /* 8 */
    step = 8;
    r = REC(MEMB, 1);
    w64(r + CTL, ELSE | UECS(1));
    load_fault(HOLE);
    st = r64(r + ST);
    CHECK(st & ~(MO | RDIP), V | UED | rd);
    CHECK(r64(r + ADDR), HOLE);
    CHECK(r64(r + INFO), 3);
    nc_store(HOLE + 0x340, 1);
    CHECK(wait_ei(), LO_SRC);
    CHECK(r64(r + ST) & ~(MO | RDIP), V | UED | UEC | wr);
    CHECK(r64(r + ADDR), HOLE + 0x340);
    CHECK(r64(r + INFO), 3);
    ack(r);
#endif

#ifndef COSIM
    CHECK(rnmi_cnt, rnmi ? 3 : 0);
#else
    CHECK(rnmi_cnt, 2);
#endif
    tohost = 1;
    for (;;)
        ;
}
