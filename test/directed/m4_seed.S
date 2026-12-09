// Zkr: the seed CSR and its mseccfg.SSEED/USEED access control. The harness
// feeds the entropy port from an LFSR, so ES16 arrives within a few reads.
//
// tohost: 1, or the number of the failing check:
//   2     M-mode csrrw seed returns ES16 within 64 reads, every read is
//         WAIT or ES16 with bits 63:16 otherwise zero
//   3     two ES16 words in a row differ
//   4     M-mode csrr seed (no write) is illegal
//   5     S-mode csrrw seed with SSEED clear is illegal
//   6     VS-mode csrrw seed with SSEED clear is illegal
//   7     U-mode csrrw seed with USEED clear is illegal
//   8     mseccfg <- SSEED | USEED reads them back
//   9     S-mode csrrw seed with SSEED set reaches the ecall
//   10    U-mode csrrw seed with USEED set reaches the ecall
//   11    VS-mode csrrw seed with SSEED set is a virtual instruction
//   12    S-mode csrr seed with SSEED set is illegal
#include "common/probe.h"

#define MPV     (1 << 39)
#define SSEED   (1 << 9)
#define USEED   (1 << 8)
#define OPST_ES16 2

#define CAUSE_ILL   2
#define CAUSE_VIRT  22
#define ECALL_U     8
#define ECALL_S     9
#define ECALL_VS    10

// Run \stub in S-mode (or U-mode with \u = 1) and check the trap cause.
.macro MODE_ACC code, stub, u, cause
    la      t6, trap_rec
    sd      zero, 0(t6)
    SET_RESUME 1f
    .if \u
    ENTER_U \stub
    .else
    ENTER_S \stub
    .endif
1:  la      t6, trap_rec
    ld      t5, 0(t6)
    li      a0, \code
    li      t0, \cause
    bne     t5, t0, fail
.endm

    .section .text
main:
    li      s0, 64
    li      s2, 0
    li      a0, 2
1:  csrrw   t0, seed, zero
    srli    t1, t0, 30
    slli    t2, t0, 34
    srli    t2, t2, 50
    bnez    t2, fail
    li      t2, OPST_ES16
    beq     t1, t2, 2f
    li      t2, 1
    bne     t1, t2, fail
    addi    s0, s0, -1
    bnez    s0, 1b
    j       fail
2:  bnez    s2, 3f
    slli    s1, t0, 48
    li      s2, 1
    li      s0, 64
    j       1b
3:  slli    t0, t0, 48
    li      a0, 3
    beq     t0, s1, fail

    la      t6, trap_rec
    sd      zero, 0(t6)
    SET_RESUME 4f
    csrr    t0, seed
4:  la      t6, trap_rec
    ld      t5, 0(t6)
    li      a0, 4
    li      t0, CAUSE_ILL
    bne     t5, t0, fail

    MODE_ACC 5, s_seed, 0, CAUSE_ILL
    li      t0, MPV
    csrs    mstatus, t0
    MODE_ACC 6, s_seed, 0, CAUSE_ILL
    MODE_ACC 7, s_seed, 1, CAUSE_ILL

    li      t0, SSEED | USEED
    csrw    mseccfg, t0
    csrr    t1, mseccfg
    and     t1, t1, t0
    li      a0, 8
    bne     t1, t0, fail

    MODE_ACC 9, s_seed, 0, ECALL_S
    MODE_ACC 10, s_seed, 1, ECALL_U
    li      t0, MPV
    csrs    mstatus, t0
    MODE_ACC 11, s_seed, 0, CAUSE_VIRT
    MODE_ACC 12, s_seed_ro, 0, CAUSE_ILL
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0

s_seed:
    csrrw   t0, seed, zero
    ecall
s_seed_ro:
    csrr    t0, seed
    ecall
