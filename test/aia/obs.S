/* IMSIC and APLIC accesses under the IO monitor of the arch harness: an
 * IMSIC M-file seteipnum_le store and read, and APLIC domaincfg store and
 * load and a sourcecfg store with a checked load. tohost = 1 at the end,
 * 3 on a failed check.
 */
.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    la   t0, bad
    csrw mtvec, t0

    li   s1, 0x24000000
    li   t1, 5
    sw   t1, 0(s1)
    lw   t2, 0(s1)
    li   s2, 0x28000000
    sw   t1, 0(s2)
    lw   t2, 0(s2)

    li   s3, 0x0C000000
    li   t1, 0x104
    sw   t1, 0(s3)
    lw   t2, 0(s3)
    li   t1, 6
    sw   t1, 8(s3)
    lw   t2, 8(s3)
    bne  t1, t2, bad
    li   s4, 0x0D000000
    lw   t2, 0(s4)

    li   t0, 1
    j    done
bad:
    li   t0, 3
done:
    la   t1, tohost
    sw   t0, 0(t1)
1:  j    1b

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost:   .dword 0
.globl fromhost
fromhost: .dword 0
