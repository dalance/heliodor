/* Directed test of the external MMIO port (target EXT at 0x40000000, the
 * harness's mmio_slave_model). In M-mode with bare translation:
 *   1 a dword write and read back
 *   2 word, half and byte reads of words written separately: the port
 *     carries the access size, so each returns its own bytes
 *   3 a byte read right after a byte write, without a fence
 *   4 the slave's read count: no read was repeated
 *   5 a read the slave answers with SLVERR: a load access fault with mtval
 *     the address
 *   6 a write the slave answers with SLVERR: no trap (the harness requires
 *     both sticky error flags of the port)
 *
 * tohost = 1 at the end; a failed check writes (step << 8) | 0xF0, an
 * unexpected trap (mcause << 8) | 0xE0.
 */

#define EXT 0x40000000

.section .text.init
.globl _start
_start:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s0, EXT

    /* 1 */
    li   a0, 1
    li   t1, 0x1122334455667788
    sd   t1, 0x10(s0)
    ld   t2, 0x10(s0)
    bne  t1, t2, fail

    /* 2 */
    li   a0, 2
    li   t1, 0xa5a5a5a5
    sw   t1, 0x20(s0)
    li   t1, 0x5a5a5a5a
    sw   t1, 0x24(s0)
    lwu  t2, 0x20(s0)
    li   t1, 0xa5a5a5a5
    bne  t1, t2, fail
    lhu  t2, 0x26(s0)
    li   t1, 0x5a5a
    bne  t1, t2, fail
    lbu  t2, 0x21(s0)
    li   t1, 0xa5
    bne  t1, t2, fail
    ld   t2, 0x20(s0)
    li   t1, 0x5a5a5a5aa5a5a5a5
    bne  t1, t2, fail

    /* 3 */
    li   a0, 3
    li   t1, 0x77
    sb   t1, 0x30(s0)
    lbu  t2, 0x30(s0)
    bne  t1, t2, fail

    /* 4: six reads so far */
    li   a0, 4
    li   t0, 0xff8
    add  t0, s0, t0
    lw   t2, 0(t0)
    li   t1, 6
    bne  t1, t2, fail

    /* 5 */
    li   a0, 5
    la   t0, fault_handler
    csrw mtvec, t0
    li   s2, 0xf00
    add  s2, s0, s2
    la   s3, 5f
    ld   t2, 0(s2)
    j    fail
5:  la   t0, trap_handler
    csrw mtvec, t0

    /* 6 */
    li   a0, 6
    li   t0, 0xe00
    add  t0, s0, t0
    sd   t1, 0(t0)
    ld   t2, 0x10(s0)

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

/* Step 5: the load access fault at s2 resumes at s3. */
fault_handler:
    csrr t0, mcause
    li   t1, 5
    bne  t0, t1, trap_handler
    csrr t0, mtval
    bne  t0, s2, trap_handler
    csrw mepc, s3
    mret

trap_handler:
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
