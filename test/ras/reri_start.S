/* Start-up, trap handlers and the NC store helper of reri.c. */
#define CSR_MNSCRATCH 0x740
#define CSR_MNEPC     0x741
#define CSR_MNCAUSE   0x742
#define MNRET         0x70200073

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

/* An exception with trap_exp set records mcause and mtval, clears trap_exp
 * and resumes after the instruction (no compressed code); any other trap
 * writes tohost = (mcause << 8) | 0xE0. */
.balign 4
trap:
    addi sp, sp, -16
    sd   t0, 0(sp)
    sd   t1, 8(sp)
    la   t0, trap_exp
    ld   t1, 0(t0)
    beqz t1, 1f
    sd   zero, 0(t0)
    csrr t1, mcause
    blt  t1, zero, 1f
    la   t0, trap_cause
    sd   t1, 0(t0)
    csrr t1, mtval
    la   t0, trap_tval
    sd   t1, 0(t0)
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    ld   t0, 0(sp)
    ld   t1, 8(sp)
    addi sp, sp, 16
    mret
1:  csrr t0, mcause
    slli t0, t0, 8
    ori  t0, t0, 0xe0
    la   t1, tohost
    sd   t0, 0(t1)
2:  j    2b

/* The RNMI handler: with rnmi_ack (the control_i address of the record the
 * test expects to signal) set, it saves that record's status_i and
 * addr_info_i, invalidates it (srdp and sinv, so the signal drops before
 * MNRET), and counts the entry with mncause and mnepc. Without rnmi_ack
 * it fails the test. */
.section .rnmi_irq, "ax", @progbits
    j    rnmi_irq

.section .text
rnmi_irq:
    csrw CSR_MNSCRATCH, t0
    addi sp, sp, -16
    sd   t1, 0(sp)
    sd   t2, 8(sp)
    la   t1, rnmi_ack
    ld   t0, 0(t1)
    beqz t0, 1f
    ld   t2, 8(t0)
    la   t1, rnmi_status
    sd   t2, 0(t1)
    ld   t2, 16(t0)
    la   t1, rnmi_addr
    sd   t2, 0(t1)
    li   t2, 0x30000
    sw   t2, 4(t0)
    fence iorw, iorw
    ld   t2, 8(t0)
    csrr t2, CSR_MNCAUSE
    la   t1, rnmi_cause
    sd   t2, 0(t1)
    csrr t2, CSR_MNEPC
    la   t1, rnmi_epc
    sd   t2, 0(t1)
    la   t1, rnmi_cnt
    ld   t2, 0(t1)
    addi t2, t2, 1
    sd   t2, 0(t1)
    ld   t1, 0(sp)
    ld   t2, 8(sp)
    addi sp, sp, 16
    csrr t0, CSR_MNSCRATCH
    .word MNRET
1:  li   t0, 0xede0
    la   t1, tohost
    sd   t0, 0(t1)
2:  j    2b

.section .rnmi_exc, "ax", @progbits
rnmi_exc:
    li   t0, 0xefe0
    la   t1, tohost
    sd   t0, 0(t1)
1:  j    1b

/* nc_store(pa, v): one store of v to the DRAM PA pa through the PBMT = NC
 * alias of pt_root (VA = PA + 0x40000000), with MPRV and MPP = S. */
.section .text
.globl nc_store
nc_store:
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
    li   t0, 0x40000000
    add  a0, a0, t0
    li   t0, 0x1800
    csrc mstatus, t0
    li   t0, 0x20800
    csrs mstatus, t0
    sd   a1, 0(a0)
    li   t0, 0x20000
    csrc mstatus, t0
    fence iorw, iorw
    ret

/* Sv39 root: [2] an RWX gigapage at PA 0x80000000, [3] the same PA with
 * PBMT = NC. A and D are set. */
.section .pt, "aw", @progbits
.align 12
pt_root:
    .dword 0
    .dword 0
    .dword (0x80000 << 10) | 0xcf
    .dword (1 << 61) | (0x80000 << 10) | 0xcf
    .fill 508, 8, 0
