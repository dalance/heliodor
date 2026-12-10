// HPM selectors 8 (cycles) and 9 (instructions retired, the per-cycle retire
// count). The cycle tolerance covers the one-instruction offset between the
// paired mcycle and mhpmcounter reads.
//
// tohost: 1, or the number of the failing check:
//   2     mhpmevent3/4 read back 8 and 9
//   3     selector 8 tracks mcycle within 16 cycles over a loop
//   4     selector 9 moves exactly as minstret over the same loop
//   5     selector 9 counted the loop (at least 2 per iteration)
//   6     MINH stops selector 8 in M
//   7     selector 10 (unimplemented) does not count
//   8     U loop: selector 9 with MINH counts the U instructions only
//   9     U loop: selector 9 with UINH counts M only (the return path)
//   10-12 counter preset 1..4 below the wrap, selector 9: OF and LCOFIP set,
//         the counter wrapped to a small value
#include "common/probe.h"

#define EV_MINH  (1 << 62)
#define EV_UINH  (1 << 60)
#define EV_OF    (1 << 63)
#define MIP_LCOF (1 << 13)
#define LOOP_N   200

.macro EXPECT code, reg, val
    li      a0, \code
    li      t1, \val
    bne     \reg, t1, fail
.endm

    .section .text
main:
    li      t0, 8
    csrw    mhpmevent3, t0
    li      t0, 9
    csrw    mhpmevent4, t0
    csrr    t0, mhpmevent3
    li      a0, 2
    li      t1, 8
    bne     t0, t1, fail
    csrr    t0, mhpmevent4
    li      t1, 9
    bne     t0, t1, fail

    csrr    s0, mcycle
    csrr    s1, mhpmcounter3
    csrr    s2, minstret
    csrr    s3, mhpmcounter4
    li      t0, LOOP_N
1:  addi    t0, t0, -1
    bnez    t0, 1b
    csrr    s4, mcycle
    csrr    s5, mhpmcounter3
    csrr    s6, minstret
    csrr    s7, mhpmcounter4
    sub     s4, s4, s0
    sub     s5, s5, s1
    sub     s6, s6, s2
    sub     s7, s7, s3
    li      a0, 3
    sub     t0, s5, s4
    addi    t0, t0, 16
    li      t1, 32
    bgtu    t0, t1, fail
    li      a0, 4
    bne     s6, s7, fail
    li      a0, 5
    li      t1, 2 * LOOP_N
    bltu    s7, t1, fail

    li      t0, EV_MINH | 8
    csrw    mhpmevent3, t0
    csrr    s0, mhpmcounter3
    li      t0, LOOP_N
1:  addi    t0, t0, -1
    bnez    t0, 1b
    csrr    s1, mhpmcounter3
    li      a0, 6
    bne     s0, s1, fail

    li      t0, 10
    csrw    mhpmevent3, t0
    csrr    s0, mhpmcounter3
    li      t0, LOOP_N
1:  addi    t0, t0, -1
    bnez    t0, 1b
    csrr    s1, mhpmcounter3
    li      a0, 7
    bne     s0, s1, fail

    li      t0, EV_MINH | 9
    csrw    mhpmevent5, t0
    li      t0, EV_UINH | 9
    csrw    mhpmevent6, t0
    csrr    s0, mhpmcounter5
    csrr    s1, mhpmcounter6
    SET_RESUME u_done
    ENTER_U u_loop
u_loop:
    li      t0, LOOP_N
1:  addi    t0, t0, -1
    bnez    t0, 1b
    ecall
u_done:
    csrr    s2, mhpmcounter5
    csrr    s3, mhpmcounter6
    sub     s2, s2, s0
    sub     s3, s3, s1
    li      a0, 8
    li      t1, 2 * LOOP_N
    bltu    s2, t1, fail
    li      t1, 2 * LOOP_N + 4
    bgtu    s2, t1, fail
    li      a0, 9
    beqz    s3, fail
    li      t1, 100
    bgeu    s3, t1, fail

    // Presets 1..4 below the wrap: a multi-instruction retire may step over
    // the all-ones value, which only the carry of the add catches.
    li      s0, 1
wrap_next:
    li      t0, 9
    csrw    mhpmevent4, t0
    li      t0, MIP_LCOF
    csrc    mip, t0
    sub     t0, zero, s0
    csrw    mhpmcounter4, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr    t2, mhpmcounter4
    csrr    t3, mhpmevent4
    csrr    t4, mip
    li      a0, 10
    li      t1, 16
    bgeu    t2, t1, fail
    li      a0, 11
    bgez    t3, fail
    li      a0, 12
    li      t1, MIP_LCOF
    and     t4, t4, t1
    beqz    t4, fail
    addi    s0, s0, 1
    li      t1, 5
    bltu    s0, t1, wrap_next

    li      t0, MIP_LCOF
    csrc    mip, t0
    csrw    mhpmevent3, zero
    csrw    mhpmevent4, zero
    csrw    mhpmevent5, zero
    csrw    mhpmevent6, zero
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0
