/* AIA directed test of the APLIC in MSI delivery mode, one hart.
 *   1 domaincfg and the fixed msiaddrcfg values (LHXS 1: one guest file)
 *   2 a detached source of the M domain: setipnum sends its MSI to the
 *     M file, and forwarding clears the APLIC pending bit
 *   3 a source delegated to the S domain reaches the S file
 *   4 genmsi of the S domain, and Busy clears
 *   5 an MSI from the APLIC taken as an MEI and claimed through mtopei
 *
 * tohost = 1 at the end; a failed check writes (step << 8) | 0xF0, an
 * unexpected trap (mcause << 8) | 0xE0.
 */

#define APLIC_M 0x0C000000
#define APLIC_S 0x0D000000

#define DOMAINCFG   0x0000
#define SOURCECFG(i) (4 * (i))
#define SETIP0      0x1C00
#define SETIPNUM    0x1CDC
#define SETIENUM    0x1EDC
#define GENMSI      0x3000
#define TARGET(i)   (0x3000 + 4 * (i))

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c
#define CSR_SISELECT 0x150
#define CSR_SIREG    0x151

#define CHECK(reg, val) \
    li   t2, val;       \
    bne  reg, t2, fail

/* Waits until (csr ireg at isel 0x80) has bit b, or fails. */
#define WAIT_EIP(sel, reg, b) \
    li   t0, 0x80;            \
    csrw sel, t0;             \
    li   t2, 1 << (b);        \
    li   t6, 2000;            \
99: csrr t1, reg;             \
    and  t1, t1, t2;          \
    bnez t1, 98f;             \
    addi t6, t6, -1;          \
    bnez t6, 99b;             \
    j    fail;                \
98:

.section .text.init
.globl _start
_start:
    li   t0, -1
    csrw pmpaddr0, t0
    li   t0, 0x1f
    csrw pmpcfg0, t0
    la   t0, m_trap
    csrw mtvec, t0
    li   s5, 0
    li   s1, APLIC_M
    li   s2, APLIC_S

    /* 1 */
    li   a0, 1
    lw   t1, DOMAINCFG(s1)
    CHECK(t1, 0xFFFFFFFF80000004)
    li   t0, 0x1BC0
    add  t0, t0, s1
    lwu  t1, 0(t0)
    CHECK(t1, 0x24000)
    lw   t1, 4(t0)
    CHECK(t1, 0xFFFFFFFF80100000)
    lwu  t1, 8(t0)
    CHECK(t1, 0x28000)

    /* 2 */
    li   a0, 2
    li   t0, 1
    sw   t0, SOURCECFG(2)(s1)
    li   t0, 7
    li   t3, TARGET(2)
    add  t3, t3, s1
    sw   t0, 0(t3)
    li   t0, 2
    li   t3, SETIENUM
    add  t3, t3, s1
    sw   t0, 0(t3)
    li   t0, 0x100
    sw   t0, DOMAINCFG(s1)
    li   t0, 2
    li   t3, SETIPNUM
    add  t3, t3, s1
    sw   t0, 0(t3)
    WAIT_EIP(CSR_MISELECT, CSR_MIREG, 7)
    li   t3, SETIP0
    add  t3, t3, s1
    lw   t1, 0(t3)
    CHECK(t1, 0)

    /* 3 */
    li   a0, 3
    li   t0, 0x400
    sw   t0, SOURCECFG(3)(s1)
    li   t0, 1
    sw   t0, SOURCECFG(3)(s2)
    lw   t1, SOURCECFG(3)(s2)
    CHECK(t1, 1)
    li   t0, 9
    li   t3, TARGET(3)
    add  t3, t3, s2
    sw   t0, 0(t3)
    li   t0, 3
    li   t3, SETIENUM
    add  t3, t3, s2
    sw   t0, 0(t3)
    li   t0, 0x100
    sw   t0, DOMAINCFG(s2)
    li   t0, 3
    li   t3, SETIPNUM
    add  t3, t3, s2
    sw   t0, 0(t3)
    WAIT_EIP(CSR_SISELECT, CSR_SIREG, 9)

    /* 4 */
    li   a0, 4
    li   t0, 11
    li   t3, GENMSI
    add  t3, t3, s2
    sw   t0, 0(t3)
    li   t6, 2000
1:  lw   t1, 0(t3)
    srli t1, t1, 12
    andi t1, t1, 1
    beqz t1, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  WAIT_EIP(CSR_SISELECT, CSR_SIREG, 11)

    /* 5 */
    li   a0, 5
    li   t0, 0x70
    csrw CSR_MISELECT, t0
    li   t0, 1
    csrw CSR_MIREG, t0
    li   t0, 0xc0
    csrw CSR_MISELECT, t0
    li   t0, 1 << 13
    csrw CSR_MIREG, t0
    li   t0, 13
    li   t3, TARGET(2)
    add  t3, t3, s1
    sw   t0, 0(t3)
    li   t0, 0x800
    csrs mie, t0
    csrsi mstatus, 8
    li   t0, 2
    li   t3, SETIPNUM
    add  t3, t3, s1
    sw   t0, 0(t3)
    li   t6, 2000
1:  bnez s5, 2f
    addi t6, t6, -1
    bnez t6, 1b
    j    fail
2:  CHECK(s4, (13 << 16) | 13)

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

/* An MEI claims through mtopei (s4) and counts in s5; anything else fails. */
m_trap:
    csrr t0, mcause
    bgez t0, bad_trap
    slli t1, t0, 1
    srli t1, t1, 1
    addi t1, t1, -11
    bnez t1, bad_trap
    csrrw s4, CSR_MTOPEI, zero
    addi s5, s5, 1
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
