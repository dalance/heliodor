// Zbkb, Zbkx and Zknh: every scalar op on one operand pair, with the forms
// riscv-tests does not cover (Zknh has no suite there).
//
// tohost: 1, or the number of the failing check:
//   2-5   sha256sig0/1, sha256sum0/1: low word only, result sign-extended
//   6-9   sha512sig0/1, sha512sum0/1
//   10    brev8
//   11    xperm8, byte indices 8 and 0xff read zero
//   12    xperm4
//   13-15 pack, packh, packw
//   16    packw sign-extends from bit 15 of rs2
//   17    zext.h is packw with rs2 = x0
//   18    funct7 0001000 with rs2 8 (past the Zknh codes): no cause 2
#include "common/probe.h"

    .option arch, +zbkb, +zbkx, +zknh

.macro EXPECT code, reg, val
    li      a0, \code
    li      t1, \val
    bne     \reg, t1, fail
.endm

    .section .text
main:
    li      s0, 0x0123456789abcdef
    li      s1, 0xfedcba9876543210

    sha256sig0 t0, s0
    EXPECT  2, t0, 0x3d5dcc4c
    sha256sig1 t0, s0
    EXPECT  3, t0, 0xffffffff9f685f13
    sha256sum0 t0, s0
    EXPECT  4, t0, 0x22210003
    sha256sum1 t0, s0
    EXPECT  5, t0, 0xffffffffd6316d8a
    sha512sig0 t0, s0
    EXPECT  6, t0, 0x6f92c77c6c4f1aa1
    sha512sig1 t0, s0
    EXPECT  7, t0, 0x70a3460dbbd4317a
    sha512sum0 t0, s0
    EXPECT  8, t0, 0xb7c57a100c7ec1ab
    sha512sum1 t0, s0
    EXPECT  9, t0, 0x7703112333475567

    brev8   t0, s0
    EXPECT  10, t0, 0x80c4a2e691d5b3f7
    li      t2, 0x090007ff03080105
    xperm8  t0, s0, t2
    EXPECT  11, t0, 0x00ef01008900cd45
    li      t2, 0x0f1e2d3c4b5a6978
    xperm4  t0, s0, t2
    EXPECT  12, t0, 0xf0e1d2c3b4a59687

    pack    t0, s0, s1
    EXPECT  13, t0, 0x7654321089abcdef
    packh   t0, s0, s1
    EXPECT  14, t0, 0x10ef
    packw   t0, s0, s1
    EXPECT  15, t0, 0x3210cdef
    li      t2, 0x8000
    packw   t0, s0, t2
    EXPECT  16, t0, 0xffffffff8000cdef
    zext.h  t0, s0
    EXPECT  17, t0, 0xcdef

    SET_RESUME 1f
    .word   (0x08 << 25) | (8 << 20) | (8 << 15) | (1 << 12) | (5 << 7) | 0x13
1:  li      a0, 18
    la      t6, trap_rec
    ld      t5, 24(t6)
    beqz    t5, fail
    sd      zero, 24(t6)
    ld      t5, 0(t6)
    li      t4, 2
    bne     t5, t4, fail
    REPORT  1

fail:
    PRINT   'f', a0
    REPORT_REG a0
