/* Smrnmi and Smdbltrp, one hart (boot_soc_harness with RNMI_EN, the RNMI
 * doorbell at DOORBELL and CRIT_EXP).
 *   1 reset values (mstatus.MDT 1, mnstatus 0, mncause 0), the Smrnmi
 *     CSRs, and MIE under MDT
 *   2 no interrupt is taken while NMIE is clear; setting NMIE lets a
 *     pending timer interrupt in, and NMIE cannot be cleared
 *   3 MNRET to S clears MDT, MNRET to M keeps it
 *   4-7 an RNMI from the doorbell in M, S, U and VS: mncause, mnepc and
 *     mnstatus, MDT untouched, and MNRET back to the interrupted mode
 *   8 an exception in the RNMI handler (NMIE clear) goes to the RNMI
 *     exception vector and sets MDT
 *   9 MPRV does not apply while NMIE is clear
 *  10 an exception in M with MDT set enters the RNMI handler with the
 *     exception's cause in mncause and leaves mcause and MDT alone
 *  11 tohost = 1, then an exception in the RNMI handler with MDT set is a
 *     critical error: the hart stops
 *
 * A failed check writes (step << 8) | 0xF0 to tohost.
 */

#define DOORBELL        0x80005000
#define DENY            0x80006000
#define CLINT_MTIMECMP  0x02004000

#define MDT     (1 << 42)
#define MPV     (1 << 39)
#define MPRV    (1 << 17)
#define MPP     0x1800
#define MPP_S   0x0800
#define MIE     0x8
#define NMIE    0x8
#define UNIMP   0xc0001073
#define MNRET   0x70200073

/* mrec (M trap handler), rrec (RNMI handler), xrec (RNMI exception
 * handler) */
#define M_CAUSE  0
#define M_EPC    8
#define M_STATUS 16
#define M_CNT    24
#define M_RESUME 32
#define R_CNT    0
#define R_EPC    8
#define R_CAUSE  16
#define R_NST    24
#define R_MST    32
#define R_MODE   40
#define R_LD     48
#define X_CNT    0
#define X_CAUSE  8
#define X_EPC    16
#define X_STATUS 24

#define CHECK(reg, val) \
    li   t2, val;       \
    bne  reg, t2, fail

.macro SET_RESUME label
    la   t0, \label
    la   t1, mrec
    sd   t0, M_RESUME(t1)
.endm

.macro ENTER mpp, label
    la   t0, \label
    csrw mepc, t0
    li   t0, MPP
    csrc mstatus, t0
    li   t0, \mpp
    csrs mstatus, t0
    mret
.endm

/* Rings the doorbell, then waits in the current mode for the RNMI handler
 * to count one more entry. Uses a0, t0, t1; a2 = rrec, s4 = the count
 * before. lo and hi bound the RNMI's mnepc. */
.macro RING_WAIT lo, hi
    li   t0, DOORBELL
    li   t1, 1
    sd   t1, 0(t0)
\lo:
    li   a0, 4000
77: ld   t1, R_CNT(a2)
    bne  t1, s4, \hi
    addi a0, a0, -1
    bnez a0, 77b
\hi:
.endm

/* The mnepc of the last RNMI lies in [lo, hi]. */
.macro CHECK_EPC lo, hi
    ld   t1, R_EPC(a2)
    la   t2, \lo
    bltu t1, t2, fail
    la   t2, \hi
    bgtu t1, t2, fail
.endm

.section .text.init
.globl _start
_start:
    /* PMP entry 0 hides DENY from S and U, entry 1 allows the rest. */
    li   t0, (DENY >> 2) | 0x1ff
    csrw pmpaddr0, t0
    li   t0, -1
    csrw pmpaddr1, t0
    li   t0, 0x1f18
    csrw pmpcfg0, t0
    la   t0, m_trap
    csrw mtvec, t0
    la   a1, mrec
    la   a2, rrec
    la   a3, xrec

    /* 1 */
    li   s1, 1
    csrr t1, mstatus
    li   t0, MDT
    and  t1, t1, t0
    beqz t1, fail
    csrr t1, mnstatus
    CHECK(t1, 0)
    csrr t1, mncause
    CHECK(t1, 0)
    li   t0, 0x123456789abcdef0
    csrw mnscratch, t0
    csrr t1, mnscratch
    bne  t1, t0, fail
    li   t0, 0x80001235
    csrw mnepc, t0
    csrr t1, mnepc
    CHECK(t1, 0x80001234)
    li   t0, 5
    csrw mncause, t0
    csrr t1, mncause
    CHECK(t1, 0)
    li   t0, 0x1000
    csrw mnstatus, t0
    csrr t1, mnstatus
    CHECK(t1, 0)
    li   t0, 0x880
    csrw mnstatus, t0
    csrr t1, mnstatus
    CHECK(t1, 0x880)
    li   t0, MIE
    csrs mstatus, t0
    csrr t1, mstatus
    andi t1, t1, MIE
    bnez t1, fail
    li   t0, MDT
    csrc mstatus, t0
    li   t0, MIE
    csrs mstatus, t0
    csrr t1, mstatus
    andi t1, t1, MIE
    beqz t1, fail
    li   t0, MDT
    csrs mstatus, t0
    csrr t1, mstatus
    andi t1, t1, MIE
    bnez t1, fail
    li   t0, MDT
    csrc mstatus, t0

    /* 2 */
    li   s1, 2
    li   t0, CLINT_MTIMECMP
    sd   zero, 0(t0)
    li   t0, 0x80
    csrw mie, t0
    li   t0, MIE
    csrs mstatus, t0
    li   a0, 300
1:  addi a0, a0, -1
    bnez a0, 1b
    ld   t1, M_CNT(a1)
    bnez t1, fail
    li   t0, NMIE
    csrs mnstatus, t0
    li   a0, 1000
1:  ld   t1, M_CNT(a1)
    bnez t1, 2f
    addi a0, a0, -1
    bnez a0, 1b
    j    fail
2:  ld   t1, M_CAUSE(a1)
    CHECK(t1, 0x8000000000000007)
    li   t0, MIE
    csrc mstatus, t0
    li   t0, CLINT_MTIMECMP
    li   t1, -1
    sd   t1, 0(t0)
    li   t0, NMIE
    csrc mnstatus, t0
    csrr t1, mnstatus
    andi t1, t1, NMIE
    beqz t1, fail

    /* 3 */
    li   s1, 3
    li   t0, MDT
    csrs mstatus, t0
    la   t0, s3_m
    csrw mnepc, t0
    li   t0, 0x1800
    csrw mnstatus, t0
    .word MNRET
    j    fail
s3_m:
    csrr t1, mstatus
    li   t0, MDT
    and  t1, t1, t0
    beqz t1, fail
    la   t0, s3_s
    csrw mnepc, t0
    li   t0, 0x0800
    csrw mnstatus, t0
    SET_RESUME 1f
    .word MNRET
    j    fail
s3_s:
    ecall
1:  ld   t1, M_CAUSE(a1)
    CHECK(t1, 9)
    ld   t1, M_EPC(a1)
    la   t2, s3_s
    bne  t1, t2, fail
    ld   t1, M_STATUS(a1)
    li   t0, MDT
    and  t1, t1, t0
    beqz t1, fail
    ld   t1, R_CNT(a2)
    bnez t1, fail

    /* 4 */
    li   s1, 4
    ld   s4, R_CNT(a2)
    RING_WAIT r4_lo, r4_hi
    beq  t1, s4, fail
    ld   t1, R_CAUSE(a2)
    CHECK(t1, 0x8000000000000000)
    ld   t1, R_NST(a2)
    CHECK(t1, 0x1800)
    ld   t1, R_MST(a2)
    li   t0, MDT
    and  t1, t1, t0
    bnez t1, fail
    CHECK_EPC r4_lo, r4_hi
    csrr t1, mnstatus
    andi t1, t1, NMIE
    beqz t1, fail

    /* 5 */
    li   s1, 5
    ld   s4, R_CNT(a2)
    SET_RESUME 1f
    ENTER MPP_S, r5_s
r5_s:
    RING_WAIT r5_lo, r5_hi
    ecall
1:  ld   t1, R_CNT(a2)
    beq  t1, s4, fail
    ld   t1, R_NST(a2)
    CHECK(t1, 0x0800)
    CHECK_EPC r5_lo, r5_hi
    ld   t1, M_CAUSE(a1)
    CHECK(t1, 9)

    /* 6 */
    li   s1, 6
    ld   s4, R_CNT(a2)
    SET_RESUME 1f
    ENTER 0, r6_u
r6_u:
    RING_WAIT r6_lo, r6_hi
    ecall
1:  ld   t1, R_CNT(a2)
    beq  t1, s4, fail
    ld   t1, R_NST(a2)
    CHECK(t1, 0)
    CHECK_EPC r6_lo, r6_hi
    ld   t1, M_CAUSE(a1)
    CHECK(t1, 8)

    /* 7 */
    li   s1, 7
    ld   s4, R_CNT(a2)
    SET_RESUME 1f
    li   t0, MPV
    csrs mstatus, t0
    ENTER MPP_S, r7_vs
r7_vs:
    RING_WAIT r7_lo, r7_hi
    ecall
1:  ld   t1, R_CNT(a2)
    beq  t1, s4, fail
    ld   t1, R_NST(a2)
    CHECK(t1, 0x0880)
    CHECK_EPC r7_lo, r7_hi
    ld   t1, M_CAUSE(a1)
    CHECK(t1, 10)

    /* 8 */
    li   s1, 8
    ld   s4, R_CNT(a2)
    ld   s5, X_CNT(a3)
    li   t0, 1
    sd   t0, R_MODE(a2)
    RING_WAIT r8_lo, r8_hi
    sd   zero, R_MODE(a2)
    ld   t1, R_CNT(a2)
    beq  t1, s4, fail
    ld   t1, X_CNT(a3)
    beq  t1, s5, fail
    ld   t1, X_CAUSE(a3)
    CHECK(t1, 2)
    ld   t1, X_EPC(a3)
    la   t2, rnmi_ill
    bne  t1, t2, fail
    ld   t1, X_STATUS(a3)
    li   t0, MDT
    and  t1, t1, t0
    beqz t1, fail
    csrr t1, mstatus
    and  t1, t1, t0
    bnez t1, fail

    /* 9 */
    li   s1, 9
    ld   s4, R_CNT(a2)
    li   t0, 2
    sd   t0, R_MODE(a2)
    sd   zero, R_LD(a2)
    RING_WAIT r9_lo, r9_hi
    sd   zero, R_MODE(a2)
    ld   t1, R_LD(a2)
    CHECK(t1, 0x5a5a5a5a5a5a5a5a)
    ld   s5, M_CNT(a1)
    SET_RESUME 1f
    li   t0, MPP
    csrc mstatus, t0
    li   t0, MPRV
    csrs mstatus, t0
    li   t0, DENY
    ld   t1, 0(t0)
    j    fail
1:  li   t0, MPRV
    csrc mstatus, t0
    ld   t1, M_CNT(a1)
    beq  t1, s5, fail
    ld   t1, M_CAUSE(a1)
    CHECK(t1, 5)

    /* 10 */
    li   s1, 10
    ld   s4, R_CNT(a2)
    li   t0, 3
    sd   t0, R_MODE(a2)
    li   t0, 0x77
    csrw mcause, t0
    li   t0, MDT
    csrs mstatus, t0
dbl_ill:
    .word UNIMP
    sd   zero, R_MODE(a2)
    ld   t1, R_CNT(a2)
    beq  t1, s4, fail
    ld   t1, R_CAUSE(a2)
    CHECK(t1, 2)
    ld   t1, R_EPC(a2)
    la   t2, dbl_ill
    bne  t1, t2, fail
    ld   t1, R_NST(a2)
    CHECK(t1, 0x1800)
    csrr t1, mcause
    CHECK(t1, 0x77)
    csrr t1, mstatus
    li   t0, MDT
    and  t1, t1, t0
    beqz t1, fail
    csrc mstatus, t0

    /* 11 */
    li   s1, 11
    li   t0, 1
    la   t1, tohost
    sw   t0, 0(t1)
    li   t0, 4
    sd   t0, R_MODE(a2)
    li   t0, DOORBELL
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

fail:
    slli t0, s1, 8
    ori  t0, t0, 0xF0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* Records the trap; resumes an exception at the M_RESUME label in M, and
 * returns from an interrupt with mie cleared. */
m_trap:
    la   s2, mrec
    csrr s3, mcause
    sd   s3, M_CAUSE(s2)
    csrr s3, mepc
    sd   s3, M_EPC(s2)
    csrr s3, mstatus
    sd   s3, M_STATUS(s2)
    ld   s3, M_CNT(s2)
    addi s3, s3, 1
    sd   s3, M_CNT(s2)
    csrr s3, mcause
    bltz s3, 1f
    ld   s3, M_RESUME(s2)
    csrw mepc, s3
    li   s3, MPP
    csrs mstatus, s3
    mret
1:  csrw mie, zero
    mret

/* The RNMI handler. Records the entry, then by R_MODE: 1 takes an
 * exception, 2 loads from DENY with MPRV and MPP = U, 3 returns past the
 * instruction at mnepc, 4 takes an exception with MDT set. Lowers the
 * doorbell before MNRET. */
rnmi_handler:
    la   s8, rrec
    csrr s9, mnepc
    sd   s9, R_EPC(s8)
    csrr s9, mncause
    sd   s9, R_CAUSE(s8)
    csrr s9, mnstatus
    sd   s9, R_NST(s8)
    csrr s9, mstatus
    sd   s9, R_MST(s8)
    ld   s9, R_CNT(s8)
    addi s9, s9, 1
    sd   s9, R_CNT(s8)
    ld   s10, R_MODE(s8)
    li   s11, 1
    bne  s10, s11, 1f
rnmi_ill:
    .word UNIMP
    j    9f
1:  li   s11, 2
    bne  s10, s11, 1f
    li   s11, MPP
    csrc mstatus, s11
    li   s11, MPRV
    csrs mstatus, s11
    li   s11, DENY
    ld   s9, 0(s11)
    li   s11, MPRV
    csrc mstatus, s11
    sd   s9, R_LD(s8)
    j    9f
1:  li   s11, 3
    bne  s10, s11, 1f
    csrr s11, mnepc
    addi s11, s11, 4
    csrw mnepc, s11
    j    9f
1:  li   s11, 4
    bne  s10, s11, 9f
    li   s11, MDT
    csrs mstatus, s11
    .word UNIMP
1:  j    1b
9:  li   s11, DOORBELL
    sd   zero, 0(s11)
    ld   s11, 0(s11)
    .word MNRET

.section .rnmi_irq, "ax"
    j    rnmi_handler

/* The RNMI exception handler: records the trap and returns past it. */
.section .rnmi_exc, "ax"
    la   s6, xrec
    csrr s7, mcause
    sd   s7, X_CAUSE(s6)
    csrr s7, mepc
    sd   s7, X_EPC(s6)
    csrr s7, mstatus
    sd   s7, X_STATUS(s6)
    ld   s7, X_CNT(s6)
    addi s7, s7, 1
    sd   s7, X_CNT(s6)
    csrr s7, mepc
    addi s7, s7, 4
    csrw mepc, s7
    mret

.section .tohost, "aw"
.globl tohost
tohost:
    .dword 0

.section .data, "aw"
.align 3
mrec:
    .dword 0, 0, 0, 0, 0
rrec:
    .dword 0, 0, 0, 0, 0, 0, 0
xrec:
    .dword 0, 0, 0, 0

.section .doorbell, "aw"
    .dword 0

.section .deny, "aw"
    .dword 0x5a5a5a5a5a5a5a5a
