/* AXI directed test of the error reporting: accesses to DRAM addresses the
 * PMA backs but the slave does not (the harness gives the slave 2 MiB of
 * the 4 MiB DRAM region), so the slave answers DECERR on R and B. In
 * S-mode under Sv39, each step expects its trap (to M) with mcause and
 * mtval, and resumes after it:
 *   1 a cacheable load: its line fill fails, load access fault
 *   2 a load whose leaf PTE lies in the hole: the walk's PTE read fails,
 *     load access fault with mtval the VA
 *   3 an AMO: its read for ownership fails, store/AMO access fault
 *   4 an LR: load access fault
 *   5 a partial store: it commits, its drain's read for ownership fails and
 *     the store is dropped, no trap
 *   6 an NC write: DECERR B, no trap
 *   7 an NC read: load access fault
 *   8 a jump into the hole: the line fill fails, instruction access fault
 *     with mtval the target
 * The harness requires both sticky error flags of the SoC (R and B).
 *
 * tohost = 1 at the end; a missing trap writes (step << 8) | 0xF0, a trap
 * other than the expected one (mcause << 8) | 0xE0.
 */

#define HOLE     0x80300000
#define NC_DELTA 0x40000000
#define PT_VA    0x140000000

.section .text.init
.globl _start
_start:
    la   t0, trap_handler
    csrw mtvec, t0

    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    li   t0, 1
    slli t0, t0, 62
    csrs menvcfg, t0
    la   t0, pt_root
    srli t0, t0, 12
    li   t1, 8
    slli t1, t1, 60
    or   t0, t0, t1
    csrw satp, t0
    sfence.vma
    li   t0, 0x1800
    csrc mstatus, t0
    li   t0, 0x0800
    csrs mstatus, t0
    la   t0, s_main
    csrw mepc, t0
    mret

/* EXPECT: a0 = step, a3 = mcause, a4 = mtval, s3 = resume address. */
#define EXPECT(step, cause, tval, resume) \
    li   a0, step;                        \
    li   a3, cause;                       \
    mv   a4, tval;                        \
    la   s3, resume

s_main:
    li   s0, HOLE

    EXPECT(1, 5, s0, 1f)
    ld   t2, 0(s0)
    j    fail
1:
    /* VA PT_VA maps through a level-1 table at HOLE + 0x1000. */
    li   s1, PT_VA
    EXPECT(2, 5, s1, 1f)
    ld   t2, 0(s1)
    j    fail
1:
    addi s1, s0, 0x100
    EXPECT(3, 7, s1, 1f)
    li   t1, 1
    amoadd.d t2, t1, (s1)
    j    fail
1:
    addi s1, s0, 0x200
    EXPECT(4, 5, s1, 1f)
    lr.d t2, (s1)
    j    fail
1:
    li   a0, 5
    li   t1, 0x5a5a
    addi s1, s0, 0x300
    sd   t1, 0(s1)
    fence rw, rw

    li   a0, 6
    li   t0, NC_DELTA
    add  a1, s0, t0
    sd   t1, 0x340(a1)
    fence rw, rw

    addi s1, a1, 0x380
    EXPECT(7, 5, s1, 1f)
    ld   t2, 0(s1)
    j    fail
1:
    li   s1, HOLE + 0x400
    EXPECT(8, 1, s1, 1f)
    jr   s1
1:
    li   t0, 1
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

fail:
    slli t0, a0, 8
    ori  t0, t0, 0xF0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

/* The expected trap resumes at s3; any other ends the test. */
trap_handler:
    csrr t0, mcause
    bne  t0, a3, bad_trap
    csrr t0, mtval
    bne  t0, a4, bad_trap
    csrw mepc, s3
    li   a3, -1
    mret

bad_trap:
    csrr t0, mcause
    slli t0, t0, 8
    ori  t0, t0, 0xE0
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost:   .dword 0
.globl fromhost
fromhost: .dword 0

/* Sv39 root: [2] RWX gigapage at PA 0x80000000, [3] the same PA with PBMT =
 * NC, [4] the same PA with PBMT = IO, [5] a pointer to a level-1 table in
 * the hole. All leaves have A and D set. */
.section .pt, "aw", @progbits
.align 12
pt_root:
    .dword 0
    .dword 0
    .dword (0x80000 << 10) | 0xcf
    .dword (1 << 61) | (0x80000 << 10) | 0xcf
    .dword (2 << 61) | (0x80000 << 10) | 0xcf
    .dword ((HOLE >> 12) + 1) << 10 | 0x01
    .fill 506, 8, 0
