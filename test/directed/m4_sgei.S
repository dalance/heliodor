// The ACT4 guest external interrupt macros of test/act/config/heliodor
// (RVMODEL_SET/CLR_GUEST_EXT_INT) on the arch harness: SET makes hgeip bit 1
// read 1 and CLR makes it read 0 again; hstatus is kept.
//
// tohost: 1, or the number of the failing check:
//   2     hgeip reads 0 at the start
//   3     hgeip reads 2 after SET
//   4     hstatus is unchanged by SET
//   5     hgeip reads 0 after CLR
//   6     hstatus is unchanged by CLR
#include "common/probe.h"
#include "../act/config/heliodor/rvmodel_macros.h"

    .section .text
main:
    li      s1, 0x80
    csrw    hstatus, s1
    csrr    s1, hstatus
    csrr    t0, hgeip
    li      a0, 2
    bnez    t0, fail

    li      s0, 1
    RVMODEL_SET_GUEST_EXT_INT(s0, t1, t2)
    li      t3, 100
1:  csrr    t0, hgeip
    li      t1, 2
    beq     t0, t1, 2f
    addi    t3, t3, -1
    bnez    t3, 1b
    li      a0, 3
    j       fail
2:  csrr    t0, hstatus
    li      a0, 4
    bne     t0, s1, fail

    RVMODEL_CLR_GUEST_EXT_INT(s0, t1, t2)
    csrr    t0, hgeip
    li      a0, 5
    bnez    t0, fail
    csrr    t0, hstatus
    li      a0, 6
    bne     t0, s1, fail
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0
