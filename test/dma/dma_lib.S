/* Shared routines of the DMA tests. a3 holds the step for fail. */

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

/* a0 .. a1 hold a2; a0 ends at a1 */
check_val:
    ld   t0, 0(a0)
    bne  t0, a2, fail
    addi a0, a0, 8
    bltu a0, a1, check_val
    ret

/* a0 .. a1 equal the dwords from a2 */
check_copy:
    ld   t0, 0(a0)
    ld   t1, 0(a2)
    bne  t0, t1, fail
    addi a0, a0, 8
    addi a2, a2, 8
    bltu a0, a1, check_copy
    ret

/* Waits until channel a0 is idle; its STATUS in a0. */
wait_idle:
    li   t6, 400000
1:  ld   t0, STATUS(a0)
    andi t1, t0, 1
    beqz t1, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  fence rw, rw
    mv   a0, t0
    ret

/* Starts channel a0 on descriptor a1 with CTRL bits a2 (START added). */
start:
    sd   a1, DESC(a0)
    fence rw, rw
    ori  a2, a2, C_START
    sd   a2, CTRL(a0)
    ret

/* Waits for an MSI at mtopei and claims it; the claimed value in a0. */
wait_ei:
    li   t6, 100000
1:  csrr a0, CSR_MTOPEI
    bnez a0, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  csrw CSR_MTOPEI, zero
    ret

/* Prints a0, t0 and t1 on the UART (the address and the two values of
 * most checks), then writes the step to tohost. */
fail:
    mv   s9, t0
    mv   s10, t1
    mv   t3, a0
    jal  t5, fail_hex
    mv   t3, s9
    jal  t5, fail_hex
    mv   t3, s10
    jal  t5, fail_hex
    slli t1, a3, 8
    ori  t1, t1, 0xf0
    li   t0, TOHOST
    sd   t1, 0(t0)
1:  j    1b

/* Prints t3 in hex and a newline; returns to t5. */
fail_hex:
    li   t4, 60
    li   t6, 0x10000000
1:  srl  t0, t3, t4
    andi t0, t0, 15
    addi t0, t0, '0'
    li   t1, '9' + 1
    blt  t0, t1, 2f
    addi t0, t0, 'a' - '9' - 1
2:  sb   t0, 0(t6)
    addi t4, t4, -4
    bgez t4, 1b
    li   t0, '\n'
    sb   t0, 0(t6)
    jr   t5

trap:
    csrr t1, mcause
    slli t1, t1, 8
    ori  t1, t1, 0xe0
    li   t0, TOHOST
    sd   t1, 0(t0)
1:  j    1b
