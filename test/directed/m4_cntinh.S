// Writable mcountinhibit: CY, IR and HPM3-31 stop mcycle, minstret and the
// hpm counters; TM reads zero. scountinhibit with menvcfg.CDE is the alias of
// the bits mcounteren delegates.
//
// tohost: 1, or the number of the failing check:
//   2     mcountinhibit <- ~0 reads 0xfffffffd
//   3-5   all inhibited: mcycle, minstret and mhpmcounter3 (event 5, memory
//         port accepts) do not move over a load/store loop
//   6     a minstret write lands while IR is set
//   7-9   all cleared: mcycle, minstret and mhpmcounter3 move
//   10    only IR set: mcycle moves, minstret does not
//   11    scountinhibit reads mcountinhibit & mcounteren
//   12    scountinhibit <- ~0 sets only the delegated bits of mcountinhibit
#include "common/probe.h"

#define MENVCFG_CDE (1 << 60)

.macro EXPECT code, reg, val
    li      a0, \code
    li      t1, \val
    bne     \reg, t1, fail
.endm

// A few loads and stores to drive event 5; clobbers t1-t3.
.macro TRAFFIC
    li      t1, 16
    li      t2, SCRATCH
1:  sd      t1, 0(t2)
    ld      t3, 0(t2)
    addi    t1, t1, -1
    bnez    t1, 1b
.endm

    .section .text
main:
    li      t0, 5
    csrw    mhpmevent3, t0
    csrw    mhpmcounter3, zero

    li      t0, -1
    csrw    mcountinhibit, t0
    csrr    t0, mcountinhibit
    li      a0, 2
    li      t1, 0xfffffffd
    bne     t0, t1, fail

    csrr    s0, mcycle
    csrr    s1, minstret
    TRAFFIC
    csrr    s2, mcycle
    csrr    s3, minstret
    csrr    s4, mhpmcounter3
    li      a0, 3
    bne     s0, s2, fail
    li      a0, 4
    bne     s1, s3, fail
    EXPECT  5, s4, 0

    li      t0, 1000
    csrw    minstret, t0
    csrr    t0, minstret
    EXPECT  6, t0, 1000

    csrw    mcountinhibit, zero
    csrr    s0, mcycle
    csrr    s1, minstret
    TRAFFIC
    csrr    s2, mcycle
    csrr    s3, minstret
    csrr    s4, mhpmcounter3
    li      a0, 7
    bgeu    s0, s2, fail
    li      a0, 8
    bgeu    s1, s3, fail
    li      a0, 9
    beqz    s4, fail

    li      t0, 4
    csrw    mcountinhibit, t0
    csrr    s0, mcycle
    csrr    s1, minstret
    TRAFFIC
    csrr    s2, mcycle
    csrr    s3, minstret
    li      a0, 10
    bgeu    s0, s2, fail
    bne     s1, s3, fail

    li      t0, MENVCFG_CDE
    csrs    menvcfg, t0
    li      t0, 0x5
    csrw    mcounteren, t0
    li      t0, 0xc
    csrw    mcountinhibit, t0
    csrr    t0, scountinhibit
    EXPECT  11, t0, 0x4
    csrw    mcountinhibit, zero
    li      t0, -1
    csrw    scountinhibit, t0
    csrr    t0, mcountinhibit
    EXPECT  12, t0, 0x5
    csrw    mcountinhibit, zero
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0
