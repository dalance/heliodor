/* DMA bandwidth and latency, two harts. Hart 0 runs each case on channel
 * 0 and prints its counters on the UART as
 *   <case> b=BYTES c=CYCLES r=REQS s=LATSUM m=LATMAX  (hex)
 *   A: a sequential copy of 16 KiB, MAXOUT 4
 *   B: 512 random line reads in a 256 KiB window, MAXOUT 4
 *   C: 256 random line reads in the same window, MAXOUT 1
 * first with hart 1 idle, then (a, b, c) with hart 1 streaming a load and
 * a store per line over 128 KiB.
 *
 * A failed check writes tohost = (step << 8) | 0xF0, a trap
 * (mcause << 8) | 0xE0.
 */
#include "dma.h"

#define UART  0x10000000
#define TRAF  0x80005000
#define TBUF  0x80300000
#define TBUFN 0x20000
#define SRC   0x80100000
#define DST   0x80140000
#define WIN   0x80200000

.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    la   t0, trap
    csrw mtvec, t0
    csrr t0, mhartid
    bnez t0, hart1
    li   s0, CH0

    li   s6, 'A'
    call cases
    li   t0, TRAF
    li   t1, 1
    sd   t1, 0(t0)
    li   t0, 5000
1:  addi t0, t0, -1
    bnez t0, 1b
    li   s6, 'a'
    call cases
    li   t0, TRAF
    li   t1, 2
    sd   t1, 0(t0)

    li   t0, TOHOST
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

/* Cases s6, s6 + 1, s6 + 2. */
cases:
    mv   s7, ra
    li   a3, 1
    li   t0, 4
    sd   t0, MAXOUT(s0)
    la   a1, d_seq
    call run
    li   a3, 2
    la   a1, d_rnd
    call run
    li   a3, 3
    li   t0, 1
    sd   t0, MAXOUT(s0)
    la   a1, d_lat
    call run
    mv   ra, s7
    ret

/* Runs descriptor a1 on channel 0 and prints case s6 (then s6 += 1). */
run:
    mv   s8, ra
    mv   a0, s0
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    mv   a0, s6
    call putc
    li   a0, ' '
    call putc
    li   a0, 'b'
    li   a1, BYTES
    call field
    li   a0, 'c'
    li   a1, CYCLES
    call field
    li   a0, 'r'
    li   a1, REQS
    call field
    li   a0, 's'
    li   a1, LATSUM
    call field
    li   a0, 'm'
    li   a1, LATMAX
    call field
    li   a0, '\n'
    call putc
    addi s6, s6, 1
    mv   ra, s8
    ret

/* Prints "<a0>=<register a1 of channel 0> ". */
field:
    mv   s9, ra
    add  s10, s0, a1
    call putc
    li   a0, '='
    call putc
    ld   a0, 0(s10)
    call puthex
    li   a0, ' '
    call putc
    mv   ra, s9
    ret

putc:
    li   t0, UART
    sb   a0, 0(t0)
    ret

puthex:
    mv   t3, a0
    li   t4, 60
1:  srl  t0, t3, t4
    andi t0, t0, 15
    addi t0, t0, '0'
    li   t1, '9' + 1
    blt  t0, t1, 3f
    addi t0, t0, 'a' - '9' - 1
3:  li   t1, UART
    sb   t0, 0(t1)
    addi t4, t4, -4
    bgez t4, 1b
    ret

hart1:
    li   a3, 0x11
    li   s0, TRAF
1:  ld   t0, 0(s0)
    beqz t0, 1b
2:  li   t1, TBUF
    li   t2, TBUF + TBUFN
3:  ld   t0, 0(t1)
    addi t0, t0, 1
    sd   t0, 0(t1)
    addi t1, t1, 64
    bltu t1, t2, 3b
    ld   t0, 0(s0)
    li   t1, 1
    beq  t0, t1, 2b
1:  j    1b

#include "dma_lib.S"

.section .desc, "aw"
d_seq: DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), SRC, DST, 0x4000, 0, 0, 0)
d_rnd: DESCR(0, CTL(OP_RANDOM, 0, 0, 12, 512), WIN, 0, 0, 0, 0, 0x2545)
d_lat: DESCR(0, CTL(OP_RANDOM, 0, 0, 12, 256), WIN, 0, 0, 0, 0, 0x9e37)

.section .tohost, "aw"
.globl tohost
tohost: .dword 0
