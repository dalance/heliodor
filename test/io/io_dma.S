/* I/O slave directed test, two harts, against the AXI master script of
 * tb/test_io_slv.veryl (io_dma_pkg). A dword written with a pattern holds
 * (tag << 32) | its address.
 *
 * Hart 0:
 *   1 writes A (tag A0, dirty in its L1), fills B and C with constants,
 *     reads D and F2 into its L1, then sets F1. The DMA reads A and writes
 *     B, C and D (partial lines, narrow beats, strobes, WRAP), then F2
 *   2 after F2: B holds the DMA pattern on 0x218..0x307, the fill around it
 *   3 C: the bytes of the narrow writes and the strobed dword, WRAP4 lines
 *   4 D: the WRAP16 pattern on both lines
 *   5 E: untouched by the FIXED write that answered SLVERR
 *   6 the DMA's MSI to the M file: mtopei is identity 9
 *   7 waits for hart 1, then tohost = 1
 * Hart 1 writes A2 (tag A1) and sets F1B, then increments the counter X
 * N times while the DMA reads it and writes X + 8 (the master checks the
 * counter never decreases), then checks the count, waits for the DMA's last
 * value at X + 8 and its MSI (identity 10), and sets F3.
 *
 * A failed check writes tohost = (step << 8) | 0xF0, a trap
 * (mcause << 8) | 0xE0.
 */

#define F1   0x80004000
#define F2   0x80004040
#define X    0x80004080
#define F3   0x800040c0
#define F1B  0x80004100
#define A    0x80005000
#define A2   0x80005100
#define B    0x80005200
#define C    0x80005400
#define D    0x80005500
#define E    0x80005600
#define N    200
#define MONO 40

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c

#define CHECK(reg, val) \
    li   t2, val;       \
    bne  reg, t2, fail

.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    la   t0, trap
    csrw mtvec, t0
    li   t0, 0xc0
    csrw CSR_MISELECT, t0
    csrr t0, mhartid
    bnez t0, hart1

    /* 1 */
    li   a3, 1
    li   t0, 1 << 9
    csrw CSR_MIREG, t0
    li   a0, A
    li   a1, A + 0x100
    li   a2, 0xa0a0a0a000000000
    call fill_pat
    li   a0, B
    li   a1, B + 0x140
    li   a2, 0x5555555555555555
    call fill_val
    li   a0, C
    li   a1, C + 0x80
    li   a2, 0xcccccccccccccccc
    call fill_val
    li   a0, D
    li   a1, D + 0x80
1:  ld   t0, 0(a0)
    addi a0, a0, 8
    bltu a0, a1, 1b
    li   t0, F2
    ld   t1, 0(t0)
    bnez t1, fail
    fence rw, rw
    li   t0, F1
    li   t1, 1
    sd   t1, 0(t0)
    li   t0, F2
1:  ld   t1, 0(t0)
    beqz t1, 1b
    CHECK(t1, 1)
    fence rw, rw

    /* 2 */
    li   a3, 2
    li   a0, B
    li   a1, B + 0x18
    li   a2, 0x5555555555555555
    call check_val
    li   a1, B + 0x108
    li   a2, 0xb0b0b0b000000000
    call check_pat
    li   a1, B + 0x140
    li   a2, 0x5555555555555555
    call check_val

    /* 3 */
    li   a3, 3
    li   t0, C
    ld   t1, 0(t0)
    CHECK(t1, 0xc0c0cccccccccccc)
    ld   t1, 8(t0)
    CHECK(t1, 0xc0c0c0c080005408)
    ld   t1, 16(t0)
    CHECK(t1, 0xcccccccccccc5410)
    ld   t1, 24(t0)
    CHECK(t1, 0xccccc0c08000cccc)
    li   a0, C + 0x20
    li   a1, C + 0x60
    li   a2, 0xcccccccccccccccc
    call check_val
    li   a1, C + 0x80
    li   a2, 0xc1c1c1c100000000
    call check_pat

    /* 4 */
    li   a3, 4
    li   a0, D
    li   a1, D + 0x80
    li   a2, 0xd0d0d0d000000000
    call check_pat

    /* 5 */
    li   a3, 5
    li   a0, E
    li   a1, E + 0x10
    li   a2, 0
    call check_val

    /* 6 */
    li   a3, 6
1:  csrr t1, CSR_MTOPEI
    beqz t1, 1b
    CHECK(t1, (9 << 16) | 9)

    /* 7 */
    li   a3, 7
    li   t0, F3
1:  ld   t1, 0(t0)
    beqz t1, 1b
    li   t0, 0x80003000
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

hart1:
    li   a3, 0x11
    li   t0, 1 << 10
    csrw CSR_MIREG, t0
    li   a0, A2
    li   a1, A2 + 0x80
    li   a2, 0xa1a1a1a100000000
    call fill_pat
    fence rw, rw
    li   t0, F1B
    li   t1, 1
    sd   t1, 0(t0)
    li   t0, X
    li   s0, N
1:  ld   t1, 0(t0)
    addi t1, t1, 1
    sd   t1, 0(t0)
    li   t2, 8
2:  addi t2, t2, -1
    bnez t2, 2b
    addi s0, s0, -1
    bnez s0, 1b
    ld   t1, 0(t0)
    CHECK(t1, N)
    li   a3, 0x12
1:  ld   t1, 8(t0)
    li   t2, MONO
    bne  t1, t2, 1b
    li   a3, 0x13
1:  csrr t1, CSR_MTOPEI
    beqz t1, 1b
    CHECK(t1, (10 << 16) | 10)
    fence rw, rw
    li   t0, F3
    li   t1, 1
    sd   t1, 0(t0)
1:  j    1b

/* a0 .. a1: (a2 | address) */
fill_pat:
    or   t0, a2, a0
    sd   t0, 0(a0)
    addi a0, a0, 8
    bltu a0, a1, fill_pat
    ret

/* a0 .. a1: a2 */
fill_val:
    sd   a2, 0(a0)
    addi a0, a0, 8
    bltu a0, a1, fill_val
    ret

/* a0 .. a1 hold (a2 | address); a0 ends at a1 */
check_pat:
    ld   t0, 0(a0)
    or   t1, a2, a0
    bne  t0, t1, fail
    addi a0, a0, 8
    bltu a0, a1, check_pat
    ret

/* a0 .. a1 hold a2; a0 ends at a1 */
check_val:
    ld   t0, 0(a0)
    bne  t0, a2, fail
    addi a0, a0, 8
    bltu a0, a1, check_val
    ret

fail:
    slli t1, a3, 8
    ori  t1, t1, 0xf0
    li   t0, 0x80003000
    sd   t1, 0(t0)
1:  j    1b

trap:
    csrr t1, mcause
    slli t1, t1, 8
    ori  t1, t1, 0xe0
    li   t0, 0x80003000
    sd   t1, 0(t0)
1:  j    1b

.section .tohost, "aw"
.globl tohost
tohost: .dword 0
