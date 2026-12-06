/* DMA engine directed test on hart 0 (other harts park).
 *   1 reset values of MAXOUT, DEVID and STATUS; PASID writes
 *   2 a list of five descriptors on channel 0: an aligned copy, a copy
 *     cut at both sides' line boundaries, a fill, a strided gather and a
 *     strided scatter, from a source the hart holds dirty
 *   3 the values and the untouched bytes around them
 *   4 a copy with MAXOUT 1 on channel 1: four requests
 *   5 random writes (channel 0) and random reads (channel 1) at once; the
 *     written lines match an LFSR model, the counters match the counts
 *   6 completion by the wire interrupt: APLIC source DMA_SRC, an MSI to
 *     the M file (identity 12)
 *   7 completion by the engine's own MSI (identity 13)
 *   8 errors: a read DECERR, a bad descriptor, a descriptor fetch DECERR,
 *     and a write DECERR that still sends the MSI; then a good copy
 *
 * A failed check writes tohost = (step << 8) | 0xF0, a trap
 * (mcause << 8) | 0xE0.
 */
#include "dma.h"

#define SRC  0x80020000
#define D1   0x80030000
#define D2   0x80030400
#define D3   0x80030600
#define D4   0x80030800
#define D5   0x80030a00
#define D6   0x80030c00
#define D7   0x80030e00
#define DEND 0x80031000
#define W    0x80040000
#define SH   0x80041000
#define R    0x80042000
#define FILLV 0xdddddddddddddddd
#define PAT  0x0123456789abcdef
#define Q    0x5a5a5a5a00c0ffee
#define HOLE 0x30000000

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
    beqz t0, 1f
2:  j    2b
1:  li   s0, CH0
    li   s1, CH1

    /* 1 */
    li   a3, 1
    ld   t1, MAXOUT(s0)
    CHECK(t1, 4)
    ld   t1, STATUS(s0)
    CHECK(t1, 0)
    li   t3, DMA_M
    ld   t1, DEVID(t3)
    CHECK(t1, 0)
    ld   t1, 0x100 + DEVID(t3)
    CHECK(t1, 1)
    li   t0, 0x1ab
    sd   t0, 0x100 + PASID(t3)
    ld   t1, 0x100 + PASID(t3)
    CHECK(t1, 0x1ab)
    sd   zero, 0x100 + PASID(t3)

    li   a0, SRC
    li   a1, SRC + 0x400
    li   a2, 0xa5a5a5a500000000
    call fill_pat
    li   a0, D1
    li   a1, DEND
    li   a2, FILLV
    call fill_val

    /* 2 */
    li   a3, 2
    mv   a0, s0
    la   a1, d_c1
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    ld   t1, BYTES(s0)
    CHECK(t1, 512 + 200 + 136 + 160 + 96)
    ld   t1, XWAIT(s0)
    CHECK(t1, 0)

    /* 3 */
    li   a3, 3
    li   a0, D1
    li   a1, D1 + 0x200
    li   a2, SRC
    call check_copy
    li   a1, D2 + 0x18
    li   a2, FILLV
    call check_val
    li   a1, D2 + 0xe0
    li   a2, SRC + 8
    call check_copy
    li   a1, D3 + 0x48
    li   a2, FILLV
    call check_val
    li   a1, D3 + 0xd0
    li   a2, PAT
    call check_val
    li   a1, D4
    li   a2, FILLV
    call check_val
    /* gather: 10 elements of 16 bytes, every 48 bytes from SRC + 0x100 */
    li   s2, 0
    li   s3, SRC + 0x100
1:  li   a1, 16
    add  a1, a0, a1
    mv   a2, s3
    call check_copy
    addi s3, s3, 48
    addi s2, s2, 1
    li   t0, 10
    bltu s2, t0, 1b
    li   a1, D5
    li   a2, FILLV
    call check_val
    /* scatter: 12 dwords from SRC + 0x200, every 24 bytes */
    li   s2, 0
    li   s3, SRC + 0x200
    li   t2, FILLV
1:  ld   t0, 0(a0)
    ld   t1, 0(s3)
    bne  t0, t1, fail
    ld   t0, 8(a0)
    bne  t0, t2, fail
    ld   t0, 16(a0)
    bne  t0, t2, fail
    addi a0, a0, 24
    addi s3, s3, 8
    addi s2, s2, 1
    li   t0, 12
    bltu s2, t0, 1b
    li   a1, DEND
    li   a2, FILLV
    call check_val

    /* 4 */
    li   a3, 4
    li   t0, 1
    sd   t0, MAXOUT(s1)
    mv   a0, s1
    la   a1, d_m1
    li   a2, 0
    call start
    mv   a0, s1
    call wait_idle
    CHECK(a0, ST_DONE)
    ld   t1, REQS(s1)
    CHECK(t1, 4)
    ld   t1, BYTES(s1)
    CHECK(t1, 256)
    ld   t1, LATMAX(s1)
    beqz t1, fail
    ld   t3, LATSUM(s1)
    bltu t3, t1, fail
    ld   t1, CYCLES(s1)
    bltu t1, t3, fail
    li   t0, 4
    sd   t0, MAXOUT(s1)
    li   a0, D6
    li   a1, D6 + 0x100
    li   a2, SRC
    call check_copy

    /* 5 */
    li   a3, 5
    li   a0, W
    li   a1, W + 16 * 64
    li   a2, 0
    call fill_val
    li   a0, SH
    li   a1, SH + 16 * 8
    call fill_val
    mv   a0, s0
    la   a1, d_rw
    li   a2, 0
    call start
    mv   a0, s1
    la   a1, d_rr
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    ld   t1, BYTES(s0)
    CHECK(t1, 32 * 64)
    mv   a0, s1
    call wait_idle
    CHECK(a0, ST_DONE)
    ld   t1, BYTES(s1)
    CHECK(t1, 64 * 64)
    ld   t1, REQS(s1)
    CHECK(t1, 64)
    /* the model: line (lfsr & 15) of W gets Q, for 32 steps from 0x1234 */
    li   t3, 0x1234
    li   t4, 32
    li   t5, 0x80200003
    li   t6, Q
    li   t2, SH
1:  andi t0, t3, 15
    slli t0, t0, 3
    add  t0, t0, t2
    sd   t6, 0(t0)
    andi t1, t3, 1
    srli t3, t3, 1
    beqz t1, 2f
    xor  t3, t3, t5
2:  addi t4, t4, -1
    bnez t4, 1b
    li   a0, W
    li   s2, SH
1:  ld   a2, 0(s2)
    addi a1, a0, 64
    call check_val
    addi s2, s2, 8
    li   t0, SH + 16 * 8
    bltu s2, t0, 1b

    /* 6 */
    li   a3, 6
    li   t0, 0xc0
    csrw CSR_MISELECT, t0
    li   t0, (1 << 12) | (1 << 13)
    csrw CSR_MIREG, t0
    li   s4, APLIC_M
    li   t0, 6
    sw   t0, SOURCECFG(DMA_SRC)(s4)
    li   t0, 12
    li   t3, TARGET(DMA_SRC)
    add  t3, t3, s4
    sw   t0, 0(t3)
    li   t0, DMA_SRC
    li   t3, SETIENUM
    add  t3, t3, s4
    sw   t0, 0(t3)
    li   t0, 0x100
    sw   t0, 0(s4)
    mv   a0, s0
    la   a1, d_irq
    li   a2, C_IE
    call start
    call wait_ei
    CHECK(a0, (12 << 16) | 12)
    ld   t1, STATUS(s0)
    CHECK(t1, ST_DONE)
    li   t0, ST_DONE
    sd   t0, STATUS(s0)
    sd   zero, CTRL(s0)
    li   t0, 2000
1:  addi t0, t0, -1
    bnez t0, 1b
    csrw CSR_MTOPEI, zero
    csrr t1, CSR_MTOPEI
    CHECK(t1, 0)
    li   a0, D7
    li   a1, D7 + 64
    li   a2, 0x77
    call check_val

    /* 7 */
    li   a3, 7
    li   t0, 0x24000000
    sd   t0, MSIADDR(s1)
    li   t0, 13
    sd   t0, MSIDATA(s1)
    mv   a0, s1
    la   a1, d_m1
    li   a2, C_MSIE
    call start
    call wait_ei
    CHECK(a0, (13 << 16) | 13)
    mv   a0, s1
    call wait_idle
    CHECK(a0, ST_DONE)

    /* 8 */
    li   a3, 8
    mv   a0, s0
    la   a1, d_e1
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_ERR(3, 1))
    ld   t1, ERRADDR(s0)
    CHECK(t1, HOLE)
    li   t0, 4
    sd   t0, STATUS(s0)
    ld   t1, STATUS(s0)
    CHECK(t1, (3 << 4) | (1 << 8))
    li   a3, 9
    mv   a0, s0
    la   a1, d_e2
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_ERR(0, 4))
    la   t0, d_e2
    ld   t1, ERRADDR(s0)
    bne  t0, t1, fail
    li   a3, 10
    mv   a0, s0
    li   a1, HOLE
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_ERR(3, 0))
    li   a3, 11
    mv   a0, s1
    la   a1, d_e4
    li   a2, C_MSIE
    call start
    call wait_ei
    CHECK(a0, (13 << 16) | 13)
    mv   a0, s1
    call wait_idle
    CHECK(a0, ST_ERR(3, 2))
    li   a3, 12
    mv   a0, s0
    la   a1, d_rec
    li   a2, 0
    call start
    mv   a0, s0
    call wait_idle
    CHECK(a0, ST_DONE)
    li   a0, D7
    li   a1, D7 + 64
    li   a2, SRC + 0x40
    call check_copy

    li   t0, TOHOST
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

#include "dma_lib.S"

.section .desc, "aw"
d_c1:  DESCR(d_c2, CTL(OP_COPY, 0, 0, 0, 0), SRC, D1, 512, 0, 0, 0)
d_c2:  DESCR(d_c3, CTL(OP_COPY, 0, 0, 0, 0), SRC + 8, D2 + 0x18, 200, 0, 0, 0)
d_c3:  DESCR(d_c4, CTL(OP_FILL, 0, 0, 0, 0), 0, D3 + 0x48, 136, 0, PAT, 0)
d_c4:  DESCR(d_c5, CTL(OP_STRIDE, 0, 1, 0, 10), SRC + 0x100, D4, 0, 48, 0, 0)
d_c5:  DESCR(0, CTL(OP_STRIDE, 1, 0, 0, 12), SRC + 0x200, D5, 0, 24, 0, 0)
d_m1:  DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), SRC, D6, 256, 0, 0, 0)
d_rw:  DESCR(0, CTL(OP_RANDOM, 1, 0, 4, 32), 0, W, 0, 0, Q, 0x1234)
d_rr:  DESCR(0, CTL(OP_RANDOM, 0, 0, 6, 64), R, 0, 0, 0, 0, 0xbeef)
d_irq: DESCR(0, CTL(OP_FILL, 0, 0, 0, 0), 0, D7, 64, 0, 0x77, 0)
d_e1:  DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), HOLE, D7, 64, 0, 0, 0)
d_e2:  DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), SRC, D7, 12, 0, 0, 0)
d_e4:  DESCR(0, CTL(OP_FILL, 0, 0, 0, 0), 0, 0x90000000, 64, 0, 0, 0)
d_rec: DESCR(0, CTL(OP_COPY, 0, 0, 0, 0), SRC + 0x40, D7, 64, 0, 0, 0)

.section .tohost, "aw"
.globl tohost
tohost: .dword 0
