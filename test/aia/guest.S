/* AIA directed test of a guest interrupt file (GEILEN = 1), one hart.
 *   1 M-mode: hgeie holds bit 1 only, mideleg.SGEIP reads one,
 *     hstatus.VGEIN keeps 1 when 5 is written, vstopei is illegal with
 *     VGEIN = 0, vsireg at 0x30 (no iprio in a guest file) is illegal
 *   2 the guest file through vsireg: eidelivery and eie
 *   3 an MSI to the guest page: hgeip, hip.VSEIP and vstopei; with hgeie
 *     and sie.SGEIE, an SGEI taken in HS
 *   4 the guest file's interrupt delivered to VS: scause 9, stopi from VS
 *     (vstopi) and a claim through stopei; sireg from VS reads the file
 *   5 VGEIN = 0 or hstateen0.IMSIC clear: stopei and sireg at 0x70 from VS
 *     are virtual instructions; vsireg from HS is illegal
 *
 * tohost = 1 at the end; a failed check writes (step << 8) | 0xF0, an
 * unexpected trap (mcause << 8) | 0xE0, an unexpected S or VS trap 0x5E0.
 */

#define IMSIC_G 0x28001000
#define ID(i)   (((i) << 16) | (i))

#define CSR_SISELECT  0x150
#define CSR_SIREG     0x151
#define CSR_STOPEI    0x15c
#define CSR_STOPI     0xdb0
#define CSR_VSISELECT 0x250
#define CSR_VSIREG    0x251
#define CSR_VSTOPEI   0x25c
#define CSR_HSTATUS   0x600
#define CSR_HIDELEG   0x603
#define CSR_HIE       0x604
#define CSR_HGEIE     0x607
#define CSR_HIP       0x644
#define CSR_HGEIP     0xe12
#define CSR_VSTVEC    0x205
#define CSR_MSTATEEN0 0x30c
#define CSR_HSTATEEN0 0x60c

#define VGEIN(n) ((n) << 12)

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
    la   t0, m_trap
    csrw mtvec, t0
    li   s5, 0
    li   t0, 7
    slli t0, t0, 58
    csrs CSR_MSTATEEN0, t0
    csrs CSR_HSTATEEN0, t0

    /* 1 */
    li   a0, 1
    li   t0, -1
    csrw CSR_HGEIE, t0
    csrr t1, CSR_HGEIE
    CHECK(t1, 2)
    csrw CSR_HGEIE, zero
    csrr t1, mideleg
    li   t2, 0x1000
    and  t1, t1, t2
    beqz t1, fail
    EXPECT(1, 2, 1f)
    csrr t1, CSR_VSTOPEI
    j    fail
1:  li   t0, VGEIN(1)
    csrs CSR_HSTATUS, t0
    li   t0, VGEIN(5)
    csrw CSR_HSTATUS, t0
    csrr t1, CSR_HSTATUS
    li   t2, VGEIN(63)
    and  t1, t1, t2
    CHECK(t1, VGEIN(1))
    csrr t1, CSR_VSTOPEI
    CHECK(t1, 0)
    li   t0, 0x30
    csrw CSR_VSISELECT, t0
    EXPECT(1, 2, 1f)
    csrr t1, CSR_VSIREG
    j    fail
1:
    /* 2 */
    li   a0, 2
    li   t0, 0x70
    csrw CSR_VSISELECT, t0
    li   t0, 1
    csrw CSR_VSIREG, t0
    csrr t1, CSR_VSIREG
    CHECK(t1, 1)
    li   t0, 0xc0
    csrw CSR_VSISELECT, t0
    li   t0, 1 << 12
    csrw CSR_VSIREG, t0
    csrr t1, CSR_VSIREG
    CHECK(t1, 1 << 12)

    /* 3 */
    li   a0, 3
    li   s1, IMSIC_G
    li   t0, 12
    sw   t0, 0(s1)
    li   t6, 2000
1:  csrr t1, CSR_HGEIP
    bnez t1, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  CHECK(t1, 2)
    csrr t1, CSR_HIP
    li   t2, 0x1400
    and  t1, t1, t2
    CHECK(t1, 0x400)
    csrr t1, CSR_VSTOPEI
    CHECK(t1, ID(12))
    li   t0, 2
    csrw CSR_HGEIE, t0
    csrr t1, CSR_HIP
    li   t2, 0x1000
    and  t1, t1, t2
    beqz t1, fail
    la   t0, s_trap
    csrw stvec, t0
    li   t0, 0x1000
    csrs mie, t0
    la   s3, 3f
    la   t0, hs_step3
    li   t1, 0
    j    to_s
hs_step3:
    csrsi sstatus, 2
    WAIT_IRQS(1)
    li   t2, (1 << 63) | 12
    bne  s6, t2, fail
    ecall
3:
    /* 4 */
    li   a0, 4
    li   t0, 0x1000
    csrc mie, t0
    li   t0, 0x400
    csrs CSR_HIDELEG, t0
    la   t0, vs_trap
    csrw CSR_VSTVEC, t0
    la   s3, 4f
    la   t0, vs_step4
    li   t1, 1
    j    to_s
vs_step4:
    li   t0, 0x200
    csrs sie, t0
    csrsi sstatus, 2
    WAIT_IRQS(2)
    CHECK(s6, 9 | (1 << 63))
    CHECK(s7, (9 << 16) | 1)
    CHECK(s4, ID(12))
    li   t0, 0x70
    csrw CSR_SISELECT, t0
    csrr t1, CSR_SIREG
    CHECK(t1, 1)
    csrr t1, CSR_STOPEI
    CHECK(t1, 0)
    ecall
4:
    /* 5 */
    li   a0, 5
    li   t0, 1
    slli t0, t0, 58
    csrc CSR_HSTATEEN0, t0
    la   s3, 5f
    la   t0, vs_step5a
    li   t1, 1
    j    to_s
vs_step5a:
    EXPECT(5, 22, 1f)
    csrr t1, CSR_STOPEI
    j    fail
1:  EXPECT(5, 22, 1f)
    csrr t1, CSR_SIREG
    j    fail
1:  la   s3, 5f
    ecall
5:  li   t0, 1
    slli t0, t0, 58
    csrs CSR_HSTATEEN0, t0
    li   t0, VGEIN(63)
    csrc CSR_HSTATUS, t0
    la   s3, 5f
    la   t0, vs_step5b
    li   t1, 1
    j    to_s
vs_step5b:
    EXPECT(5, 22, 1f)
    csrr t1, CSR_STOPEI
    j    fail
1:  EXPECT(5, 22, 1f)
    csrr t1, CSR_SIREG
    j    fail
1:  la   s3, 5f
    ecall
5:  la   s3, 5f
    la   t0, hs_step5c
    li   t1, 0
    j    to_s
hs_step5c:
    EXPECT(5, 2, 1f)
    csrr t1, CSR_VSIREG
    j    fail
1:  EXPECT(5, 2, 1f)
    csrr t1, CSR_VSTOPEI
    j    fail
1:  la   s3, 5f
    ecall
5:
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

/* Enters HS (t1 = 0) or VS (t1 = 1) at t0. */
to_s:
    csrw mepc, t0
    li   t0, 0x1800
    csrc mstatus, t0
    li   t0, 0x0800
    csrs mstatus, t0
    li   t0, 1
    slli t0, t0, 39
    csrc mstatus, t0
    beqz t1, 1f
    csrs mstatus, t0
1:  mret

/* M-mode traps, using t0 and t1 only (the steps wait with t2 and t6). An
 * ecall from HS or VS returns to M at s3. Any other exception must be the
 * expected one, which resumes at s3 in the mode it came from. */
m_trap:
    csrr t0, mcause
    bltz t0, bad_trap
    addi t1, t0, -9
    beqz t1, m_ecall
    addi t1, t0, -10
    beqz t1, m_ecall
    bne  t0, a3, bad_trap
    csrw mepc, s3
    li   a3, -1
    mret
m_ecall:
    li   t0, 0x1800
    csrs mstatus, t0
    li   t0, 1
    slli t0, t0, 39
    csrc mstatus, t0
    csrw mepc, s3
    mret

bad_trap:
    csrr t0, mcause
    slli t0, t0, 8
    ori  t0, t0, 0xE0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* HS traps: only the SGEI, which records scause (s6) and turns hgeie off. */
s_trap:
    csrr s6, scause
    bgez s6, s_bad
    csrw CSR_HGEIE, zero
    addi s5, s5, 1
    sret
s_bad:
    li   t0, 0x5E0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* VS traps: only the SEI, which records scause (s6) and stopi (s7) and
 * claims through stopei (s4). */
vs_trap:
    csrr s6, scause
    bgez s6, s_bad
    csrr s7, CSR_STOPI
    csrrw s4, CSR_STOPEI, zero
    addi s5, s5, 1
    sret

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost:   .dword 0
.globl fromhost
fromhost: .dword 0
