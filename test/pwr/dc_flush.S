# Whole-dcache flush before a power-down (2 harts). Hart 1 dirties REG_A
# (dwords 0 and 7 of 128 lines, every set twice) and REG_S (12 lines of one
# set, more than its ways), raises FLAG and sleeps in WFI with no interrupt
# enabled. The tb asks hart 1's dcache to flush at FLUSH_CY and resets it
# when the flush is done, so data still only in it is lost. Hart 0 stores
# dword 0 of the odd lines of REG_A from the top while the flush walks the
# sets from the bottom, then after CHK_CY reads everything back.
#
# tohost = 1 | (errors << 1); a trap writes 0x99.

#define REG_A   0x80010000
#define REG_S   0x80020000
#define FLAG    0x80030040
#define RACE_CY 30100
#define CHK_CY  60000

        .option norvc
        .section .text.init
        .globl _start
_start:
        la      t0, trap
        csrw    mtvec, t0
        csrr    s0, mhartid
        beqz    s0, hart0

        li      s1, REG_A
        li      t1, 0
        li      s2, 128
1:      li      t2, 0xa000
        add     t2, t2, t1
        sd      t2, 0(s1)
        sd      t2, 56(s1)
        addi    s1, s1, 64
        addi    t1, t1, 1
        blt     t1, s2, 1b

        li      s1, REG_S
        li      t1, 0
        li      s2, 12
        li      s3, 4096
2:      li      t2, 0x5000
        add     t2, t2, t1
        sd      t2, 0(s1)
        add     s1, s1, s3
        addi    t1, t1, 1
        blt     t1, s2, 2b

        fence   rw, rw
        li      s1, FLAG
        li      t1, 1
        sd      t1, 0(s1)
        fence   rw, rw
3:      wfi
        j       3b

hart0:
        li      s1, FLAG
1:      ld      t1, 0(s1)
        beqz    t1, 1b

        li      t2, RACE_CY
2:      csrr    t1, mcycle
        bltu    t1, t2, 2b
        li      t1, 127
3:      slli    t3, t1, 6
        li      s1, REG_A
        add     s1, s1, t3
        li      t2, 0xb000
        add     t2, t2, t1
        sd      t2, 0(s1)
        addi    t1, t1, -2
        bgez    t1, 3b
        fence   rw, rw

        li      t2, CHK_CY
4:      csrr    t1, mcycle
        bltu    t1, t2, 4b

        li      s4, 0
        li      s1, REG_A
        li      t1, 0
        li      s2, 128
5:      li      t2, 0xa000
        add     t2, t2, t1
        ld      t3, 56(s1)
        beq     t3, t2, 6f
        addi    s4, s4, 1
6:      andi    t4, t1, 1
        beqz    t4, 7f
        li      t2, 0xb000
        add     t2, t2, t1
7:      ld      t3, 0(s1)
        beq     t3, t2, 8f
        addi    s4, s4, 1
8:      addi    s1, s1, 64
        addi    t1, t1, 1
        blt     t1, s2, 5b

        li      s1, REG_S
        li      t1, 0
        li      s2, 12
        li      s3, 4096
9:      li      t2, 0x5000
        add     t2, t2, t1
        ld      t3, 0(s1)
        beq     t3, t2, 10f
        addi    s4, s4, 1
10:     add     s1, s1, s3
        addi    t1, t1, 1
        blt     t1, s2, 9b

        slli    t1, s4, 1
        ori     t1, t1, 1
        j       report

trap:   li      t1, 0x99
report: la      t0, tohost
        sd      t1, 0(t0)
11:     j       11b

        .section .tohost, "aw", @progbits
        .align  6
        .globl  tohost
tohost: .dword  0
