// P19: WFI and WRS wait until their wake condition.
//
// The Sstc timer is the wake source (menvcfg.STCE, mie.STIE, mideleg 0):
// pending and locally enabled, it ends a WFI whatever mstatus.MIE.
//   1  WFI with MIE clear returns only once time >= stimecmp
//   2  WFI with the interrupt already pending returns at once
//   3  WFI with MIE set takes the interrupt (STI), mepc the next
//      instruction
//   4  WRS.NTO holding a reservation, nothing pending: returns after a
//      bounded wait, and not at once
//   5  WRS.STO, the same
//   6  WRS.NTO without a reservation returns at once
// The probe stops at the first failing sub-case (tohost 0xB019 + s << 16).
#include "common/probe.h"

#define CSR_STIMECMP 0x14d
#define CSR_MENVCFG  0x30a
#define MIP_STIP     (1 << 5)
#define SLEEP_TICKS  200
#define FAST_CYCLES  100
#define WRS_MIN      128

    .section .text
main:
    li      t0, 1
    slli    t0, t0, 63
    csrs    CSR_MENVCFG, t0
    li      t0, -1
    csrw    CSR_STIMECMP, t0
    li      t0, MIP_STIP
    csrw    mie, t0
    csrci   mstatus, 8

    // 1: sleep until the timer.
    csrr    t0, time
    addi    s1, t0, SLEEP_TICKS
    csrw    CSR_STIMECMP, s1
    wfi
    csrr    t1, time
    bltu    t1, s1, bug_1

    // 2: pending, so no wait.
    csrr    t0, mip
    andi    t0, t0, MIP_STIP
    beqz    t0, odd
    rdcycle s2
    wfi
    rdcycle s3
    sub     t0, s3, s2
    li      t1, FAST_CYCLES
    bgeu    t0, t1, bug_2

    // 3: the interrupt is taken after the WFI. The local handler clears
    // mie, so the interrupt is not taken again once MIE is restored.
    la      t0, irq_entry
    csrw    mtvec, t0
    csrr    t0, time
    addi    t0, t0, SLEEP_TICKS
    csrw    CSR_STIMECMP, t0
    csrsi   mstatus, 8
wfi_3:
    wfi
next_3:
    j       bug_3
after_irq:
    csrci   mstatus, 8
    la      t0, trap_entry
    csrw    mtvec, t0
    li      t0, -1
    csrw    CSR_STIMECMP, t0
    li      t1, (1 << 63) | 5
    bne     s5, t1, bug_3
    la      t1, next_3
    bne     s6, t1, bug_3

    // 4: WRS.NTO with a reservation, nothing to wake it but the timeout.
    la      s4, wrs_word
    lr.d    t0, (s4)
    rdcycle s2
    .word   0x00d00073
    rdcycle s3
    sub     t0, s3, s2
    li      t1, WRS_MIN
    bltu    t0, t1, bug_4
    sc.d    t0, zero, (s4)

    // 5: WRS.STO, the same.
    lr.d    t0, (s4)
    rdcycle s2
    .word   0x01d00073
    rdcycle s3
    sub     t0, s3, s2
    li      t1, WRS_MIN
    bltu    t0, t1, bug_5
    sc.d    t0, zero, (s4)

    // 6: no reservation (the sc.d cleared it), no wait.
    rdcycle s2
    .word   0x00d00073
    rdcycle s3
    sub     t0, s3, s2
    li      t1, FAST_CYCLES
    bgeu    t0, t1, bug_6

    REPORT  1

    .align 2
irq_entry:
    csrr    s5, mcause
    csrr    s6, mepc
    csrw    mie, zero
    la      t0, after_irq
    csrw    mepc, t0
    mret

bug_1:
    REPORT  CODE_BUG_SUB(0x19, 1)
bug_2:
    REPORT  CODE_BUG_SUB(0x19, 2)
bug_3:
    REPORT  CODE_BUG_SUB(0x19, 3)
bug_4:
    REPORT  CODE_BUG_SUB(0x19, 4)
bug_5:
    REPORT  CODE_BUG_SUB(0x19, 5)
bug_6:
    REPORT  CODE_BUG_SUB(0x19, 6)
odd:
    REPORT  CODE_ODD(0x19)

    .section .data
    .align 3
wrs_word: .dword 0
