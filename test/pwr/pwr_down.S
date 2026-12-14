# A hart's power-down and restart (2 harts, PWR_EN). Hart 1 dirties REG_A
# (dwords 0 and 7 of 128 lines, every set twice) and REG_S (12 lines of one
# set, more than its ways), asks pwr_ctrl to power it down with only a
# start to wake it, raises FLAG and sleeps in WFI with no interrupt enabled.
# Hart 0 stores dword 0 of the odd lines of REG_A from the top as soon as
# hart 1's sequence leaves ON, so some stores meet the flush and the rest
# the probes answered for the hart that is off. Once hart 1 is off (STATUS
# OFF and DOWN) hart 0 reads everything back and starts hart 1, which runs
# from the reset address again with its caches erased, reads everything
# back too and reports through RES1 and DONE1.
#
# tohost = 1 | (errors << 1); a trap writes 0x99.

#define CTRL1   0x03050010
#define STAT1   0x03050018
#define REG_A   0x80010000
#define REG_S   0x80020000
#define FLAG    0x80030040
#define BOOTS   0x80030080
#define DONE1   0x800300c0
#define RES1    0x80030100

        .option norvc
        .section .text.init
        .globl _start
_start:
        la      t0, trap
        csrw    mtvec, t0
        csrr    s0, mhartid
        beqz    s0, hart0

        li      s1, BOOTS
        ld      t1, 0(s1)
        addi    t1, t1, 1
        sd      t1, 0(s1)
        li      t2, 1
        bne     t1, t2, again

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
        li      s1, CTRL1
        li      t1, 3
        sd      t1, 0(s1)
        fence   rw, rw
        li      s1, FLAG
        li      t1, 1
        sd      t1, 0(s1)
        fence   rw, rw
3:      wfi
        j       3b

again:
        jal     check
        li      s1, RES1
        sd      s4, 0(s1)
        fence   rw, rw
        li      s1, DONE1
        li      t1, 1
        sd      t1, 0(s1)
4:      wfi
        j       4b

hart0:
        li      s1, FLAG
1:      ld      t1, 0(s1)
        beqz    t1, 1b

        li      s1, STAT1
2:      ld      t1, 0(s1)
        andi    t1, t1, 3
        beqz    t1, 2b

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

        li      s1, STAT1
        li      t2, 6
4:      ld      t1, 0(s1)
        andi    t1, t1, 7
        bne     t1, t2, 4b

        jal     check
        mv      s5, s4

        li      s1, STAT1
        li      t1, 1
        sd      t1, 0(s1)

        li      s1, DONE1
5:      ld      t1, 0(s1)
        beqz    t1, 5b
        li      s1, RES1
        ld      t1, 0(s1)
        add     s5, s5, t1

        li      s1, STAT1
        ld      t1, 0(s1)
        andi    t1, t1, 3
        beqz    t1, 6f
        addi    s5, s5, 1
6:      li      s1, CTRL1
        ld      t1, 0(s1)
        andi    t1, t1, 1
        beqz    t1, 7f
        addi    s5, s5, 1
7:      li      s1, BOOTS
        ld      t1, 0(s1)
        li      t2, 2
        beq     t1, t2, 8f
        addi    s5, s5, 1
8:      slli    t1, s5, 1
        ori     t1, t1, 1
        j       report

# s4 = the lines of REG_A and REG_S that do not hold what both harts stored.
check:
        li      s4, 0
        li      s1, REG_A
        li      t1, 0
        li      s2, 128
1:      li      t2, 0xa000
        add     t2, t2, t1
        ld      t3, 56(s1)
        beq     t3, t2, 2f
        addi    s4, s4, 1
2:      andi    t4, t1, 1
        beqz    t4, 3f
        li      t2, 0xb000
        add     t2, t2, t1
3:      ld      t3, 0(s1)
        beq     t3, t2, 4f
        addi    s4, s4, 1
4:      addi    s1, s1, 64
        addi    t1, t1, 1
        blt     t1, s2, 1b

        li      s1, REG_S
        li      t1, 0
        li      s2, 12
        li      s3, 4096
5:      li      t2, 0x5000
        add     t2, t2, t1
        ld      t3, 0(s1)
        beq     t3, t2, 6f
        addi    s4, s4, 1
6:      add     s1, s1, s3
        addi    t1, t1, 1
        blt     t1, s2, 5b
        ret

trap:   li      t1, 0x99
report: la      t0, tohost
        sd      t1, 0(t0)
9:      j       9b

        .section .tohost, "aw", @progbits
        .align  6
        .globl  tohost
tohost: .dword  0
