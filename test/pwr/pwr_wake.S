# Wake sources of the power sequence (2 harts, PWR_EN), with the CLINT.
#   A  hart 1 asks for a power-down that MTIP may end while MTIP is already
#      pending (mtimecmp 0). MTIP is not in mie, so the core keeps waiting,
#      but the sequence gives up after the flush: hart 0 sees STATUS leave
#      ON and come back with REQ and DOWN clear, then sends MSIP, which is
#      in mie and ends hart 1's WFI.
#   B  hart 1 clears MSIP, moves mtimecmp out of reach and asks for a
#      power-down that MSIP may end. Hart 0 waits for STATUS OFF and DOWN
#      and sends MSIP again; hart 1 restarts from the reset address, clears
#      MSIP and raises DONE1.
# tohost = 1 | (errors << 1); a trap writes 0x99.

#define MSIP1   0x02000004
#define MTCMP1  0x02004008
#define CTRL1   0x03050010
#define STAT1   0x03050018
#define FLAG    0x80030040
#define BOOTS   0x80030080
#define DONE1   0x800300c0
#define FLAG2   0x80030140

        .option norvc
        .section .text.init
        .globl _start
_start:
        la      t0, trap
        csrw    mtvec, t0
        csrr    s0, mhartid
        beqz    s0, hart0

        li      s1, MSIP1
        sw      zero, 0(s1)
        li      s1, BOOTS
        ld      t1, 0(s1)
        addi    t1, t1, 1
        sd      t1, 0(s1)
        li      t2, 1
        bne     t1, t2, again

        li      t1, 8
        csrw    mie, t1
        li      s1, MTCMP1
        sd      zero, 0(s1)
        li      s1, CTRL1
        li      t1, 17
        sd      t1, 0(s1)
        fence   rw, rw
        li      s1, FLAG
        li      t1, 1
        sd      t1, 0(s1)
        fence   rw, rw
        wfi

        li      s1, MSIP1
        sw      zero, 0(s1)
        li      s1, MTCMP1
        li      t1, -1
        sd      t1, 0(s1)
        li      s1, CTRL1
        li      t1, 33
        sd      t1, 0(s1)
        fence   rw, rw
        li      s1, FLAG2
        li      t1, 1
        sd      t1, 0(s1)
        fence   rw, rw
1:      wfi
        j       1b

again:
        li      s1, DONE1
        li      t1, 1
        sd      t1, 0(s1)
2:      wfi
        j       2b

hart0:
        li      s5, 0
        li      s1, FLAG
1:      ld      t1, 0(s1)
        beqz    t1, 1b
        li      s1, STAT1
2:      ld      t1, 0(s1)
        andi    t1, t1, 3
        beqz    t1, 2b
3:      ld      t1, 0(s1)
        andi    t1, t1, 3
        bnez    t1, 3b
        ld      t1, 0(s1)
        andi    t1, t1, 4
        beqz    t1, 4f
        addi    s5, s5, 1
4:      li      s1, CTRL1
        ld      t1, 0(s1)
        andi    t1, t1, 1
        beqz    t1, 5f
        addi    s5, s5, 1
5:      li      s1, MSIP1
        li      t1, 1
        sw      t1, 0(s1)

        li      s1, FLAG2
6:      ld      t1, 0(s1)
        beqz    t1, 6b
        li      s1, STAT1
        li      t2, 6
7:      ld      t1, 0(s1)
        andi    t1, t1, 7
        bne     t1, t2, 7b
        li      s1, MSIP1
        li      t1, 1
        sw      t1, 0(s1)

        li      s1, DONE1
8:      ld      t1, 0(s1)
        beqz    t1, 8b
        li      s1, STAT1
        ld      t1, 0(s1)
        andi    t1, t1, 3
        beqz    t1, 9f
        addi    s5, s5, 1
9:      li      s1, CTRL1
        ld      t1, 0(s1)
        andi    t1, t1, 1
        beqz    t1, 10f
        addi    s5, s5, 1
10:     li      s1, BOOTS
        ld      t1, 0(s1)
        li      t2, 2
        beq     t1, t2, 11f
        addi    s5, s5, 1
11:     slli    t1, s5, 1
        ori     t1, t1, 1
        j       report

trap:   li      t1, 0x99
report: la      t0, tohost
        sd      t1, 0(t0)
12:     j       12b

        .section .tohost, "aw", @progbits
        .align  6
        .globl  tohost
tohost: .dword  0
