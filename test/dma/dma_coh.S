/* DMA coherence with NHARTS harts (built for 2 and 4).
 *
 * 1 Harts 1 .. NHARTS-1 each increment their dword of line X, N times,
 *   while channel 0 copies X to OUT 64 times (a stride op of one line with
 *   stride 0). Every hart's dword must not decrease from one copy to the
 *   next nor pass N, and the last copy, taken after the harts are done,
 *   must hold N.
 * 2 ROUNDS rounds: hart 0 writes a descriptor list (fill BUF with the
 *   round's value, or copy it from SRC, which hart 0 writes first; then
 *   write the round number to FLAG) and starts channel 1. The other harts,
 *   holding BUF from the round before, poll FLAG, then read BUF and must
 *   see the round's data; hart 0 checks it too.
 *
 * A failed check writes tohost = (step << 8) | 0xF0 (step + 0x10 * hart
 * for harts other than 0), a trap (mcause << 8) | 0xE0.
 */
#include "dma.h"

#define GO     0x80005000
#define ACK    0x80005040 /* a line per hart */
#define X      0x80005400
#define FLAG   0x80005800
#define OUT    0x80020000
#define BUF    0x80030000
#define BUFN   0x400
#define SRC    0x80031000
#define DLIST  0x80032000
#define N      300
#define ROUNDS 4

.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    la   t0, trap
    csrw mtvec, t0
    csrr s11, mhartid
    bnez s11, hart_n

    /* 1 */
    li   a3, 1
    li   s0, CH0
    li   s1, CH1
    li   t0, GO
    li   t1, 1
    sd   t1, 0(t0)
    mv   a0, s0
    la   a1, d_mono
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    /* the harts done: ACK of each is 0x100 */
    li   s2, 1
1:  li   t0, NHARTS
    bgeu s2, t0, 3f
    slli t0, s2, 6
    li   t1, ACK
    add  t0, t0, t1
2:  ld   t1, 0(t0)
    beqz t1, 2b
    addi s2, s2, 1
    j    1b
3:  fence rw, rw
    mv   a0, s0
    la   a1, d_last
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    /* for each hart h >= 1: OUT[i * 64 + 8h] never decreases, stays <= N */
    li   s2, 1
1:  li   t0, NHARTS
    bgeu s2, t0, 4f
    slli s3, s2, 3
    li   t0, OUT
    add  s3, s3, t0
    li   s4, 0          /* previous */
    li   s5, 65
2:  ld   t1, 0(s3)
    mv   a0, s3
    mv   t0, s4
    bltu t1, s4, fail
    li   t2, N
    bltu t2, t1, fail
    mv   s4, t1
    addi s3, s3, 64
    addi s5, s5, -1
    bnez s5, 2b
    CHECK(s4, N)
    addi s2, s2, 1
    j    1b
4:

    /* 2 */
    li   a3, 2
    li   a0, SRC
    li   a1, SRC + BUFN
    li   a2, 0x5c5c5c5c00000000
    call fill_pat
    li   s2, 1
5:  /* the list at DLIST: the BUF op, then FLAG := round */
    li   t3, DLIST
    addi t0, t3, 64
    sd   t0, 0(t3)
    andi t1, s2, 1
    li   t0, CTL(OP_COPY, 0, 0, 0, 0)
    beqz t1, 6f
    li   t0, CTL(OP_FILL, 0, 0, 0, 0)
6:  sd   t0, 8(t3)
    li   t0, SRC
    sd   t0, 16(t3)
    li   t0, BUF
    sd   t0, 24(t3)
    li   t0, BUFN
    sd   t0, 32(t3)
    sd   zero, 40(t3)
    li   t0, 0x0101010101010101
    mul  t0, t0, s2
    sd   t0, 48(t3)
    sd   zero, 56(t3)
    sd   zero, 64(t3)
    li   t0, CTL(OP_FILL, 0, 0, 0, 0)
    sd   t0, 72(t3)
    li   t0, FLAG
    sd   t0, 88(t3)
    li   t0, 8
    sd   t0, 96(t3)
    sd   s2, 112(t3)
    mv   a0, s1
    mv   a1, t3
    li   a2, 0
    call start
    mv   a0, s1
    call wait_idle
    CHECK(a0, ST_DONE)
    mv   a0, s2
    call check_buf
    /* the other harts ack the round */
    li   s3, 1
1:  li   t0, NHARTS
    bgeu s3, t0, 3f
    slli t0, s3, 6
    li   t1, ACK
    add  t0, t0, t1
2:  ld   t1, 0(t0)
    bne  t1, s2, 2b
    addi s3, s3, 1
    j    1b
3:  addi s2, s2, 1
    li   t0, ROUNDS + 1
    bltu s2, t0, 5b

    li   t0, TOHOST
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

hart_n:
    addi a3, s11, 0
    slli a3, a3, 4
    addi a3, a3, 1
    slli s3, s11, 6
    li   t0, ACK
    add  s3, s3, t0     /* this hart's ACK */
    slli s4, s11, 3
    li   t0, X
    add  s4, s4, t0     /* this hart's dword of X */
    li   t0, GO
1:  ld   t1, 0(t0)
    beqz t1, 1b
    li   s5, N
1:  ld   t1, 0(s4)
    addi t1, t1, 1
    sd   t1, 0(s4)
    li   t2, 4
2:  addi t2, t2, -1
    bnez t2, 2b
    addi s5, s5, -1
    bnez s5, 1b
    fence rw, rw
    li   t1, 0x100
    sd   t1, 0(s3)

    addi a3, a3, 1
    /* BUF into this hart's L1 before the first round */
    li   a0, BUF
    li   a1, BUF + BUFN
1:  ld   t0, 0(a0)
    addi a0, a0, 8
    bltu a0, a1, 1b
    li   s2, 1
5:  li   t0, FLAG
1:  ld   t1, 0(t0)
    bne  t1, s2, 1b
    fence r, r
    mv   a0, s2
    call check_buf
    fence rw, rw
    sd   s2, 0(s3)
    addi s2, s2, 1
    li   t0, ROUNDS + 1
    bltu s2, t0, 5b
1:  j    1b

/* BUF holds round a0's data: odd rounds the fill 0x0101..01 * a0, even
 * rounds SRC's pattern. */
check_buf:
    mv   t3, ra
    andi t1, a0, 1
    li   a2, 0x0101010101010101
    mul  a2, a2, a0
    li   t0, BUF
    mv   a1, t0
    li   t0, BUFN
    add  a1, a1, t0
    beqz t1, 1f
    li   a0, BUF
    call check_val
    mv   ra, t3
    ret
1:  li   a0, BUF
    li   a2, SRC
    call check_copy
    mv   ra, t3
    ret

#include "dma_lib.S"

.section .desc, "aw"
d_mono: DESCR(0, CTL(OP_STRIDE, 0, 3, 0, 64), X, OUT, 0, 0, 0, 0)
d_last: DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), X, OUT + 64 * 64, 64, 0, 0, 0)

.section .tohost, "aw"
.globl tohost
tohost: .dword 0
