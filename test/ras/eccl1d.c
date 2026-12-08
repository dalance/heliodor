/* SECDED and poison of the L1D data (boot_soc_harness with ECC_EN,
 * RERI_EN, RNMI_EN, MAP_RAS, one hart). A store of a | INJ_D | mode to
 * ECC_INJ (the harness's ECC_INJ_PA) makes the next write of the L1D dword
 * at PA a store data bit 0 flipped, with DBL also bit 1 (the check byte is
 * of the intended data). Every report goes to record 1 of the hart bank.
 *
 *   1 one bit in a dirty line, read: the load is corrected (a CE, ec 3,
 *     tt 4, the line's PA) and the dword written back (no second report)
 *   2 one bit in a dirty line, flushed: the writeback is corrected (a CE,
 *     tt 6) and DRAM holds the right value
 *   3 two bits in a clean line, read: the line is dropped and refetched
 *     (a CE, tt 4)
 *   4 two bits in a dirty line, read: the line is poisoned (a UED, ec 3,
 *     tt 4); the load, a load of another dword and an AMO take a hardware
 *     error (cause 19, mtval the address) and add no report
 *   5 the poisoned line is cleaned: the writeback is a UEC (ec 26, tt 7),
 *     signalled with uecs = 2 as an RNMI
 *   6 one bit, then a byte store into the dword: the merge reads the line,
 *     corrects it (a CE, tt 5) and stores the right merged dword
 *   7 two bits in a dirty line, then a byte store into the dword: the merge
 *     finds the error (the line is poisoned, a UED with tt 5) and keeps the
 *     dword poisoned; a load of it takes a hardware error
 *   8 byte, half and word stores over a buffer with no error: the values
 *     are right and no record is valid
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

#define REC(b, r) ((b) + 64 + 64 * (r))
#define CTL  0
#define ST   8
#define ADDR 16

#define ELSE    1UL
#define UECS(x) ((u64)(x) << 6)

#define V       1UL
#define CE      2UL
#define UED     4UL
#define UEC     8UL
#define TT(x)   ((u64)(x) << 8)
#define SPA     (1UL << 12)
#define EC(x)   ((u64)(x) << 24)
/* status_i: v, the classes, mo, tt, iv, ait and ec */
#define ST_MASK 0xff003f4fUL

#define INJ_D (1UL << 62)
#define DBL   (1UL << 61)

#define csrs(csr, v) __asm__ volatile("csrs %0, %1" ::"i"(csr), "r"(v))
#define csrc(csr, v) __asm__ volatile("csrc %0, %1" ::"i"(csr), "r"(v))

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 trap_exp, trap_cause, trap_tval;
volatile u64 rnmi_ack, rnmi_status, rnmi_addr, rnmi_cause, rnmi_epc, rnmi_cnt;

static int step;

static volatile u64 lines[8][8] __attribute__((aligned(64)));
static volatile u64 buf[64] __attribute__((aligned(64)));

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
/* cbo.flush: the line leaves every cache for DRAM; cbo.clean: written back */
static inline void flush(u64 a) { __asm__ volatile(".insn i 0x0f, 2, x0, 2(%0)" ::"r"(a) : "memory"); }
static inline void clean(u64 a) { __asm__ volatile(".insn i 0x0f, 2, x0, 1(%0)" ::"r"(a) : "memory"); }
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

#define REC1 REC(HARTB, 1)

static u64 val(int s, u64 i) { return 0x5a00000000000000UL | ((u64)s << 16) | i; }

/* Fill line s with its values (it is then dirty in the L1D). */
static volatile u64 *fill(int s)
{
    volatile u64 *ln = lines[s];
    for (u64 i = 0; i < 8; i++)
        ln[i] = val(s, i);
    fence();
    return ln;
}

/* Inject into dword i of ln and store its value again (a whole dword, so
 * the write carries the flip). */
static void inject(volatile u64 *ln, u64 i, u64 mode)
{
    w64(ECC_INJ, (u64)&ln[i] | INJ_D | mode);
    fence();
    ln[i] = val(step, i);
    fence();
}

static void expect(u64 st, volatile u64 *ln)
{
    CHECK(r64(REC1 + ST) & ST_MASK, st);
    CHECK(r64(REC1 + ADDR), (u64)ln);
    w32(REC1 + CTL + 4, 0x30000);
    CHECK(r64(REC1 + ST) & V, 0);
}

static u64 load_trap(volatile u64 *p)
{
    trap_cause = 0;
    trap_exp = 1;
    (void)*p;
    return trap_cause;
}

static u64 amo_trap(volatile u64 *p)
{
    u64 r;
    trap_cause = 0;
    trap_exp = 1;
    __asm__ volatile("amoadd.d %0, %1, (%2)" : "=r"(r) : "r"(1UL), "r"(p) : "memory");
    return trap_cause;
}

int main(void)
{
    volatile u64 *ln;

    /* Smdbltrp: leave MDT; Smrnmi: take RNMIs */
    csrc(0x300, 1UL << 42);
    csrs(0x744, 8);

    step = 1;
    ln = fill(1);
    inject(ln, 3, 0);
    CHECK(ln[3], val(1, 3));
    expect(V | CE | TT(4) | SPA | EC(3), ln);
    CHECK(ln[3], val(1, 3));
    CHECK(r64(REC1 + ST) & V, 0);

    step = 2;
    ln = fill(2);
    inject(ln, 5, 0);
    flush((u64)ln);
    fence();
    expect(V | CE | TT(6) | SPA | EC(3), ln);
    for (u64 i = 0; i < 8; i++)
        CHECK(ln[i], val(2, i));
    CHECK(r64(REC1 + ST) & V, 0);

    step = 3;
    ln = fill(3);
    flush((u64)ln);
    fence();
    w64(ECC_INJ, (u64)&ln[2] | INJ_D | DBL);
    fence();
    CHECK(ln[0], val(3, 0));
    CHECK(ln[2], val(3, 2));
    expect(V | CE | TT(4) | SPA | EC(3), ln);
    for (u64 i = 0; i < 8; i++)
        CHECK(ln[i], val(3, i));
    CHECK(r64(REC1 + ST) & V, 0);

    step = 4;
    ln = fill(4);
    inject(ln, 4, DBL);
    CHECK(load_trap(&ln[4]), 19);
    CHECK(trap_tval, (u64)&ln[4]);
    expect(V | UED | TT(4) | SPA | EC(3), ln);
    CHECK(load_trap(&ln[1]), 19);
    CHECK(trap_tval, (u64)&ln[1]);
    CHECK(amo_trap(&ln[6]), 19);
    CHECK(trap_tval, (u64)&ln[6]);
    CHECK(r64(REC1 + ST) & V, 0);

    step = 5;
    w64(REC1 + CTL, ELSE | UECS(2));
    rnmi_ack = REC1;
    clean((u64)ln);
    fence();
    for (int i = 0; i < 10000 && rnmi_cnt == 0; i++)
        ;
    CHECK(rnmi_cnt, 1);
    CHECK(rnmi_cause, 1UL << 63);
    CHECK(rnmi_status & ST_MASK, V | UEC | TT(7) | SPA | EC(26));
    CHECK(rnmi_addr, (u64)ln);
    CHECK(r64(REC1 + ST) & V, 0);
    rnmi_ack = 0;
    w64(REC1 + CTL, ELSE);

    step = 6;
    ln = fill(6);
    inject(ln, 6, 0);
    *((volatile uint8_t *)&ln[6] + 1) = 0xc3;
    fence();
    expect(V | CE | TT(5) | SPA | EC(3), ln);
    CHECK(ln[6], (val(6, 6) & ~0xff00UL) | 0xc300UL);
    CHECK(r64(REC1 + ST) & V, 0);

    step = 7;
    ln = fill(7);
    inject(ln, 0, DBL);
    *((volatile uint8_t *)&ln[0] + 2) = 0x3c;
    fence();
    expect(V | UED | TT(5) | SPA | EC(3), ln);
    CHECK(load_trap(&ln[0]), 19);
    w32(REC1 + CTL + 4, 0x30000);

    step = 8;
    for (u64 i = 0; i < 64; i++)
        buf[i] = i * 0x0101010101010101UL;
    for (u64 i = 0; i < 64; i++) {
        volatile uint8_t *b = (volatile uint8_t *)&buf[i];
        b[i & 7] = 0xee;
        *(volatile uint16_t *)(b + (((i >> 3) & 3) << 1)) ^= 0x1111;
        *(volatile uint32_t *)(b + 4) += 1;
    }
    fence();
    for (u64 i = 0; i < 64; i++) {
        u64 e = i * 0x0101010101010101UL;
        e = (e & ~(0xffUL << (8 * (i & 7)))) | (0xeeUL << (8 * (i & 7)));
        e ^= 0x1111UL << (16 * ((i >> 3) & 3));
        e = (e & 0xffffffffUL) | ((u64)(uint32_t)((e >> 32) + 1) << 32);
        CHECK(buf[i], e);
    }
    for (u64 i = 0; i < 64; i += 8)
        flush((u64)&buf[i]);
    fence();
    for (u64 i = 0; i < 64; i++)
        buf[i] = ~i;
    for (u64 i = 0; i < 64; i++)
        CHECK(buf[i], ~i);
    CHECK(r64(REC(HARTB, 1) + ST) & V, 0);
    CHECK(r64(REC(HARTB, 0) + ST) & V, 0);
    CHECK(r64(REC(MEMB, 0) + ST) & V, 0);
    CHECK(rnmi_cnt, 1);

    tohost = 1;
    for (;;)
        ;
}
