// scountinhibit writes leave the bits mcounteren does not delegate:
// mcountinhibit 0x8 (HPM3, not delegated), mcounteren 0x5 and an
// scountinhibit write of 0 keep HPM3 set.
//
// tohost: 1, or 2 when mcountinhibit is not 0x8 after the write.
#include "common/probe.h"

#define MENVCFG_CDE (1 << 60)

    .section .text
main:
    li      t0, MENVCFG_CDE
    csrs    menvcfg, t0
    li      t0, 0x5
    csrw    mcounteren, t0
    li      t0, 0xd
    csrw    mcountinhibit, t0
    csrw    scountinhibit, zero
    csrr    t0, mcountinhibit
    li      a0, 2
    li      t1, 0x8
    bne     t0, t1, fail
    csrw    mcountinhibit, zero
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0
