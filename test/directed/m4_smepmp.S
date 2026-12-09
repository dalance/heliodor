// Smepmp: mseccfg.RLB, MML and MMWP and the MML permission table.
//
// Layout under MML (entries 0-2 after the rewrite in main):
//   entry 0  tohost page           shared RW (L=0, RW=01, X=1)
//   entry 1  0x80000000, 32 KiB    shared execute, M read (L=1, RW=01, X=1)
//   entry 2  .data, 32 KiB         shared RW
//   entry 3  TPAGE                 the configuration under test
//   TPAGE and NPAGE hold an ecall at offset 0; NPAGE matches no entry.
// MML and MMWP stay set until reset, so the checks run in one order: RLB,
// then MML, then the pmpcfg write rules without RLB, then MMWP.
//
// tohost: 1, or the number of the failing check:
//   2     RLB set with no locked entry reads 1
//   0x20 + c  MML table: LRWX = c on entry 3, faults of M R/W/X and S R/W/X
//         (bits 0-5, printed as 'a') differ from the Smepmp table
//   3     no matching entry under MML: M R/W allowed, M X and S R/W/X denied
//   4     mseccfg <- 0 clears RLB and keeps MML
//   5     RLB cannot be set again while an entry is locked
//   6     pmpcfg with L=1, X=1 (M-only execute) is ignored under MML
//   7     pmpcfg with L=1, RW=01, X=0 (locked shared region) is ignored
//   8     pmpcfg with LRWX=1111 is accepted
//   9     MMWP is set and MML kept
//   10    MMWP: an M load with no matching entry faults
#include "common/probe.h"

#define TPAGE 0x80030000
#define NPAGE 0x80040000
#define NAPOT(base, size) (((base) >> 2) | (((size) >> 3) - 1))
#define A_NAPOT 0x18
#define CFG_L   0x80

#define MSECCFG_MML  1
#define MSECCFG_MMWP 2
#define MSECCFG_RLB  4

#define ECALL_INSN 0x00000073

// Fault of one M access: a0 = 1 if it trapped with \cause; clobbers t0, t5,
// t6 and ra.
.macro M_ACC insn, cause
    la      t6, trap_rec
    sd      zero, 0(t6)
    SET_RESUME 1f
    \insn
1:  la      t6, trap_rec
    ld      t5, 0(t6)
    li      t0, \cause
    sub     t5, t5, t0
    seqz    a0, t5
.endm

// Fault of one S access through stub \stub: the stub ends in ecall
// (cause 9), so any other cause is the access fault.
.macro S_ACC stub
    SET_RESUME 1f
    ENTER_S \stub
1:  la      t6, trap_rec
    ld      t5, 0(t6)
    addi    t5, t5, -9
    snez    a0, t5
.endm

    .section .text
main:
    // ecall at offset 0 of TPAGE and NPAGE, written while M is unrestricted.
    li      t0, ECALL_INSN
    li      s3, TPAGE
    sw      t0, 0(s3)
    li      s4, NPAGE
    sw      t0, 0(s4)
    fence.i

    li      t0, MSECCFG_RLB
    csrw    mseccfg, t0
    csrr    t0, mseccfg
    andi    t0, t0, 7
    li      a0, 2
    li      t1, MSECCFG_RLB
    bne     t0, t1, fail

    // M-only rules for the switch to MML, then MML and the shared rules.
    li      t0, NAPOT(TOHOST_PA, 0x1000)
    csrw    pmpaddr0, t0
    li      t0, NAPOT(0x80000000, 0x8000)
    csrw    pmpaddr1, t0
    li      t0, NAPOT(0x80008000, 0x8000)
    csrw    pmpaddr2, t0
    li      t0, NAPOT(TPAGE, 0x1000)
    csrw    pmpaddr3, t0
    li      t0, ((CFG_L | A_NAPOT | 3) << 16) | ((CFG_L | A_NAPOT | 5) << 8) | (CFG_L | A_NAPOT | 3)
    csrw    pmpcfg0, t0
    li      t0, MSECCFG_RLB | MSECCFG_MML
    csrw    mseccfg, t0
    li      s5, ((A_NAPOT | 6) << 16) | ((CFG_L | A_NAPOT | 6) << 8) | (A_NAPOT | 6)
    csrw    pmpcfg0, s5

    li      s6, 0
mml_loop:
    andi    t0, s6, 7
    andi    t1, s6, 8
    slli    t1, t1, 4
    or      t0, t0, t1
    ori     t0, t0, A_NAPOT
    slli    t0, t0, 24
    or      t0, t0, s5
    csrw    pmpcfg0, t0

    li      s7, 0
    M_ACC   "ld t1, 8(s3)", 5
    or      s7, s7, a0
    M_ACC   "sd zero, 8(s3)", 7
    slli    a0, a0, 1
    or      s7, s7, a0
    M_ACC   "jalr ra, 0(s3)", 1
    slli    a0, a0, 2
    or      s7, s7, a0
    S_ACC   s_ld
    slli    a0, a0, 3
    or      s7, s7, a0
    S_ACC   s_sd
    slli    a0, a0, 4
    or      s7, s7, a0
    S_ACC   s_jmp
    slli    a0, a0, 5
    or      s7, s7, a0

    la      t0, mml_table
    add     t0, t0, s6
    lbu     t0, 0(t0)
    addi    a0, s6, 0x20
    beq     t0, s7, 1f
    PRINT   'a', s7
    j       fail
1:  addi    s6, s6, 1
    li      t0, 16
    bltu    s6, t0, mml_loop

    // No matching entry (NPAGE).
    mv      s3, s4
    li      s7, 0
    M_ACC   "ld t1, 8(s3)", 5
    or      s7, s7, a0
    M_ACC   "sd zero, 8(s3)", 7
    slli    a0, a0, 1
    or      s7, s7, a0
    M_ACC   "jalr ra, 0(s3)", 1
    slli    a0, a0, 2
    or      s7, s7, a0
    S_ACC   s_ld
    slli    a0, a0, 3
    or      s7, s7, a0
    S_ACC   s_sd
    slli    a0, a0, 4
    or      s7, s7, a0
    S_ACC   s_jmp
    slli    a0, a0, 5
    or      s7, s7, a0
    li      a0, 3
    li      t0, 0x3c
    bne     s7, t0, fail

    // pmpcfg write rules without RLB; entry 3 unlocked R first.
    li      t0, (A_NAPOT | 1) << 24
    or      t0, t0, s5
    csrw    pmpcfg0, t0
    csrw    mseccfg, zero
    csrr    t0, mseccfg
    andi    t0, t0, 7
    li      a0, 4
    li      t1, MSECCFG_MML
    bne     t0, t1, fail
    li      t0, MSECCFG_RLB
    csrs    mseccfg, t0
    csrr    t0, mseccfg
    andi    t0, t0, 7
    li      a0, 5
    bne     t0, t1, fail

    li      s7, (A_NAPOT | 1) << 24
    or      s7, s7, s5
    li      t0, (CFG_L | A_NAPOT | 4) << 24
    or      t0, t0, s5
    csrw    pmpcfg0, t0
    csrr    t0, pmpcfg0
    li      a0, 6
    bne     t0, s7, fail
    li      t0, (CFG_L | A_NAPOT | 2) << 24
    or      t0, t0, s5
    csrw    pmpcfg0, t0
    csrr    t0, pmpcfg0
    li      a0, 7
    bne     t0, s7, fail
    li      s7, (CFG_L | A_NAPOT | 7) << 24
    or      s7, s7, s5
    csrw    pmpcfg0, s7
    csrr    t0, pmpcfg0
    li      a0, 8
    bne     t0, s7, fail

    li      t0, MSECCFG_MMWP
    csrw    mseccfg, t0
    csrr    t0, mseccfg
    andi    t0, t0, 7
    li      a0, 9
    li      t1, MSECCFG_MML | MSECCFG_MMWP
    bne     t0, t1, fail
    M_ACC   "ld t1, 8(s4)", 5
    beqz    a0, 1f
    REPORT  1
1:  REPORT  10

s_ld:
    ld      t1, 8(s3)
    ecall
s_sd:
    sd      zero, 8(s3)
    ecall
s_jmp:
    jalr    ra, 0(s3)

fail:
    PRINT   'f', a0
    REPORT_REG a0

    .section .data
mml_table:
    .byte   0x3f, 0x37, 0x34, 0x27, 0x1f, 0x17, 0x24, 0x07
    .byte   0x3f, 0x3e, 0x1b, 0x3c, 0x3b, 0x3a, 0x1a, 0x36
