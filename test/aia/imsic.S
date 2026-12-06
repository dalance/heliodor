/* AIA directed test of the IMSIC interrupt files and the Smaia/Ssaia CSRs,
 * two harts. Hart 0 runs the steps; hart 1 waits for an MSI from hart 0.
 *   1 M-mode legality: mtopei and mtopi read zero, mireg with miselect 0x71
 *     or 0x81 and vstopei (no guest file) are illegal, iprio reads zero,
 *     hvictl reads back what was written
 *   2 an MSI to hart 0's M file: MEI, mtopei claims it; an identity not
 *     enabled stays pending without an interrupt
 *   3 eithreshold holds an identity at or above it back
 *   4 an MSI to the S file, taken in S-mode: stopi and stopei
 *   5 mstateen0.IMSIC and AIA clear: stopei, sireg at 0x70 and stopi
 *     are illegal from S
 *   6 a virtual SEI: mvien.SEIP with mideleg.SEI clear, mvip.SEIP set
 *     and sie.SEIE set from S trap into S; stopei is illegal from S
 *   7 an MSI from hart 0 to hart 1's M file
 *
 * tohost = 1 at the end; a failed check writes (step << 8) | 0xF0, an
 * unexpected trap (mcause << 8) | 0xE0, an unexpected S trap 0x5E0.
 */

#define IMSIC_M 0x24000000
#define IMSIC_S 0x28000000
#define ID(i)   (((i) << 16) | (i))

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c
#define CSR_MTOPI    0xfb0
#define CSR_MVIEN    0x308
#define CSR_MVIP     0x309
#define CSR_SISELECT 0x150
#define CSR_SIREG    0x151
#define CSR_STOPEI   0x15c
#define CSR_STOPI    0xdb0
#define CSR_HVIEN    0x608
#define CSR_HVICTL   0x609
#define CSR_VSTOPEI  0x25c
#define CSR_MSTATEEN0 0x30c

/* An expected exception: a0 = step, a3 = mcause, s3 = resume address. */
#define EXPECT(step, cause, resume) \
    li   a0, step;                  \
    li   a3, cause;                 \
    la   s3, resume

#define CHECK(reg, val) \
    li   t2, val;       \
    bne  reg, t2, fail

/* Waits until s5 reaches n, or fails. */
#define WAIT_IRQS(n)    \
    li   t2, n;         \
    li   t6, 20000;     \
99: beq  s5, t2, 98f;   \
    addi t6, t6, -1;    \
    bnez t6, 99b;       \
    j    fail;          \
98:

.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    csrr t0, mhartid
    bnez t0, hart1

    la   t0, m_trap
    csrw mtvec, t0
    li   s5, 0

    /* 1 */
    li   a0, 1
    csrr t1, CSR_MTOPEI
    CHECK(t1, 0)
    csrr t1, CSR_MTOPI
    CHECK(t1, 0)
    li   t0, 0x71
    csrw CSR_MISELECT, t0
    EXPECT(1, 2, 1f)
    csrr t1, CSR_MIREG
    j    fail
1:  li   t0, 0x81
    csrw CSR_MISELECT, t0
    EXPECT(1, 2, 1f)
    csrr t1, CSR_MIREG
    j    fail
1:  EXPECT(1, 2, 1f)
    csrr t1, CSR_VSTOPEI
    j    fail
1:  li   t0, 0x30
    csrw CSR_MISELECT, t0
    csrr t1, CSR_MIREG
    CHECK(t1, 0)
    csrr t1, CSR_HVIEN
    CHECK(t1, 0)
    li   t0, 0x40090105
    csrw CSR_HVICTL, t0
    csrr t1, CSR_HVICTL
    CHECK(t1, 0x40090105)
    csrw CSR_HVICTL, zero

    /* 2 */
    li   a0, 2
    li   t0, 0x70
    csrw CSR_MISELECT, t0
    li   t0, 1
    csrw CSR_MIREG, t0
    li   t0, 0xc0
    csrw CSR_MISELECT, t0
    li   t0, 0x28
    csrw CSR_MIREG, t0
    csrr t1, CSR_MIREG
    CHECK(t1, 0x28)
    li   t0, 0x800
    csrs mie, t0
    csrsi mstatus, 8
    li   s1, IMSIC_M
    li   t0, 5
    sw   t0, 0(s1)
    WAIT_IRQS(1)
    CHECK(s4, ID(5))
    li   t0, 0x80
    csrw CSR_MISELECT, t0
    csrr t1, CSR_MIREG
    CHECK(t1, 0)
    li   t0, 6
    sw   t0, 0(s1)
    fence
    li   t6, 200
1:  addi t6, t6, -1
    bnez t6, 1b
    csrr t1, CSR_MIREG
    CHECK(t1, 0x40)
    csrr t1, CSR_MTOPEI
    CHECK(t1, 0)
    li   t0, 0x40
    csrc CSR_MIREG, t0
    csrr t1, CSR_MIREG
    CHECK(t1, 0)
    li   t1, 1
    bne  s5, t1, fail

    /* 3 */
    li   a0, 3
    li   t0, 0x72
    csrw CSR_MISELECT, t0
    li   t0, 5
    csrw CSR_MIREG, t0
    sw   t0, 0(s1)
    fence
    li   t6, 200
1:  addi t6, t6, -1
    bnez t6, 1b
    li   t1, 1
    bne  s5, t1, fail
    csrr t1, CSR_MTOPEI
    CHECK(t1, 0)
    csrr t1, mip
    li   t2, 0x800
    and  t1, t1, t2
    bnez t1, fail
    li   t0, 6
    csrw CSR_MIREG, t0
    WAIT_IRQS(2)
    CHECK(s4, ID(5))
    csrw CSR_MIREG, zero

    /* 4 */
    li   a0, 4
    li   t0, 0x7
    slli t0, t0, 58
    csrs CSR_MSTATEEN0, t0
    li   t0, 0x200
    csrs mideleg, t0
    la   s3, 4f
    li   a2, 0
    la   t0, s_step4
    j    to_s
s_step4:
    la   t0, s_trap
    csrw stvec, t0
    li   t0, 0x70
    csrw CSR_SISELECT, t0
    li   t0, 1
    csrw CSR_SIREG, t0
    li   t0, 0xc0
    csrw CSR_SISELECT, t0
    li   t0, 0x80
    csrw CSR_SIREG, t0
    li   t0, 0x200
    csrs sie, t0
    csrsi sstatus, 2
    li   s2, IMSIC_S
    li   t0, 7
    sw   t0, 0(s2)
    WAIT_IRQS(3)
    CHECK(s4, ID(7))
    CHECK(s6, (9 << 16) | 1)
    li   t0, 0x30
    csrw CSR_SISELECT, t0
    csrr t1, CSR_SIREG
    CHECK(t1, 0)
    EXPECT(4, 2, 1f)
    csrr t1, CSR_MTOPI
    j    fail
1:  li   a2, 1
    la   s3, 4f
    ecall
4:
    /* 5 */
    li   a0, 5
    li   t0, 1
    slli t0, t0, 58
    csrc CSR_MSTATEEN0, t0
    la   t0, s_step5
    j    to_s
s_step5:
    EXPECT(5, 2, 1f)
    csrr t1, CSR_STOPEI
    j    fail
1:  li   t0, 0x70
    csrw CSR_SISELECT, t0
    EXPECT(5, 2, 1f)
    csrr t1, CSR_SIREG
    j    fail
1:  li   a2, 1
    la   s3, 5f
    ecall
5:  li   t0, 3
    slli t0, t0, 58
    csrc CSR_MSTATEEN0, t0
    la   t0, s_step5b
    j    to_s
s_step5b:
    EXPECT(5, 2, 1f)
    csrr t1, CSR_STOPI
    j    fail
1:  li   a2, 1
    la   s3, 5f
    ecall
5:  li   t0, 3
    slli t0, t0, 58
    csrs CSR_MSTATEEN0, t0

    /* 6 */
    li   a0, 6
    li   t0, 0x200
    csrc mideleg, t0
    csrw CSR_MVIEN, t0
    csrr t1, CSR_MVIEN
    CHECK(t1, 0x200)
    csrs CSR_MVIP, t0
    csrr t1, sip
    CHECK(t1, 0x200)
    csrr t1, mip
    li   t2, 0x200
    and  t1, t1, t2
    bnez t1, fail
    csrr t1, CSR_STOPI
    CHECK(t1, 0)
    li   s7, 1
    la   t0, s_step6
    j    to_s
s_step6:
    csrsi sstatus, 2
    li   t0, 0x200
    csrs sie, t0
    WAIT_IRQS(4)
    CHECK(s6, (9 << 16) | 1)
    EXPECT(6, 2, 1f)
    csrr t1, CSR_STOPEI
    j    fail
1:  li   a2, 1
    la   s3, 6f
    ecall
6:  csrw CSR_MVIEN, zero
    li   s7, 0

    /* 7 */
    li   a0, 7
    la   s1, flags
1:  ld   t1, 0(s1)
    beqz t1, 1b
    li   t0, IMSIC_M + 0x1000
    li   t1, 2
    sw   t1, 0(t0)
    li   t6, 20000
1:  ld   t1, 8(s1)
    bnez t1, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  CHECK(t1, ID(2))

    li   t0, 1
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

fail:
    slli t0, a0, 8
    ori  t0, t0, 0xF0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* Enters S-mode at t0. */
to_s:
    csrw mepc, t0
    li   t0, 0x1800
    csrc mstatus, t0
    li   t0, 0x0800
    csrs mstatus, t0
    mret

/* Hart 0 M-mode traps, using t0 and t1 only (the steps wait with t2 and
 * t6). An MEI claims through mtopei (s4) and counts in s5.
 * An ecall from S is a request in a2: 1 returns to M at s3, 2 clears
 * mvip.SEIP. Any other exception must be the expected one, which resumes at
 * s3 in the mode it came from. */
m_trap:
    csrr t0, mcause
    bltz t0, m_irq
    li   t1, 9
    beq  t0, t1, m_ecall
    bne  t0, a3, bad_trap
    csrw mepc, s3
    li   a3, -1
    mret
m_irq:
    slli t1, t0, 1
    srli t1, t1, 1
    addi t1, t1, -11
    bnez t1, bad_trap
    csrrw s4, CSR_MTOPEI, zero
    addi s5, s5, 1
    mret
m_ecall:
    li   t1, 2
    beq  a2, t1, 1f
    li   t0, 0x1800
    csrs mstatus, t0
    csrw mepc, s3
    mret
1:  li   t0, 0x200
    csrc CSR_MVIP, t0
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

bad_trap:
    csrr t0, mcause
    slli t0, t0, 8
    ori  t0, t0, 0xE0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* Hart 0 S-mode traps: only SEI. stopi goes to s6. A real SEI claims
 * through stopei (s4); the virtual one (s7) asks M to clear mvip.SEIP. */
s_trap:
    csrr t0, scause
    bgez t0, s_bad
    slli t1, t0, 1
    srli t1, t1, 1
    addi t1, t1, -9
    bnez t1, s_bad
    csrr s6, CSR_STOPI
    bnez s7, 1f
    csrrw s4, CSR_STOPEI, zero
    addi s5, s5, 1
    sret
1:  li   a2, 2
    ecall
    addi s5, s5, 1
    sret
s_bad:
    li   t0, 0x5E0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* Hart 1: enables identity 2 of its M file, says so, and records the
 * identity it claims. */
hart1:
    la   t0, h1_trap
    csrw mtvec, t0
    li   t0, 0x70
    csrw CSR_MISELECT, t0
    li   t0, 1
    csrw CSR_MIREG, t0
    li   t0, 0xc0
    csrw CSR_MISELECT, t0
    li   t0, 4
    csrw CSR_MIREG, t0
    la   s1, flags
    li   t0, 0x800
    csrs mie, t0
    csrsi mstatus, 8
    li   t0, 1
    sd   t0, 0(s1)
1:  wfi
    j    1b
h1_trap:
    csrrw t0, CSR_MTOPEI, zero
    sd   t0, 8(s1)
    mret

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost:   .dword 0
.globl fromhost
fromhost: .dword 0

.section .barrier, "aw", @progbits
.align 6
flags:    .dword 0, 0
