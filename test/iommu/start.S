/* Start-up and the trap handler of iommu.c. */
#define CSR_MTOPEI 0x35c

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
2:  wfi
    j    2b
1:  la   sp, _stack_top
    la   t0, _bss_start
    la   t1, _bss_end
3:  bgeu t0, t1, 4f
    sd   zero, 0(t0)
    addi t0, t0, 8
    j    3b
4:  call main
5:  j    5b

/* An external interrupt claims mtopei into irq_seen; an exception writes
 * tohost = (mcause << 8) | 0xE0. */
.balign 4
trap:
    addi sp, sp, -16
    sd   t0, 0(sp)
    sd   t1, 8(sp)
    csrr t0, mcause
    bgez t0, 1f
    csrrw t0, CSR_MTOPEI, zero
    la   t1, irq_seen
    sd   t0, 0(t1)
    ld   t0, 0(sp)
    ld   t1, 8(sp)
    addi sp, sp, 16
    mret
1:  slli t0, t0, 8
    ori  t0, t0, 0xe0
    la   t1, tohost
    sd   t0, 0(t1)
2:  j    2b
