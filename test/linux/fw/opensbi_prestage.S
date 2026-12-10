/* ROM pre-stage in front of OpenSBI fw_dynamic in DRAM.
 *
 * Every hart runs it from the reset PC 0 and jumps to OpenSBI with
 *   a0 = mhartid, a1 = DTB_ADDR, a2 = &fw_dynamic_info (in this ROM).
 * fw_dynamic_info names KERNEL_ADDR in S-mode as the next stage and hart 0
 * as the boot hart, so the cold boot path is the same on every run.
 *
 * Smrnmi and Smdbltrp: mnstatus.NMIE resets to 0 (a trap into M then goes
 * to the RNMI exception vector) and mstatus.MDT to 1. OpenSBI clears MDT
 * itself but sets NMIE only through a platform hook the generic platform
 * lacks, so this stage sets it. The vectors are fixed in hardware at
 * soc_pkg::RNMI_IRQ_OFF and RNMI_EXC_OFF from the reset PC; each records
 * the trap in x9, x11, x12 and stops with x3 = 0xEC (RNMI) or 0xED
 * (exception with NMIE clear).
 */

#ifndef DTB_ADDR
#error "DTB_ADDR not set"
#endif
#ifndef FW_ADDR
#define FW_ADDR 0x80000000
#endif
/* fw_dynamic_info options: bit 0 (SBI_SCRATCH_NO_BOOT_PRINTS) drops the
 * boot banner, which the tests do not read. */
#ifndef FW_OPTIONS
#define FW_OPTIONS 1
#endif
#ifndef KERNEL_ADDR
#define KERNEL_ADDR 0x80200000
#endif

    .section .text.start, "ax"
    .global _start
    /* The vectors are placed with .org, which linker relaxation would shift. */
    .option norelax
_start:
    csrw mie, zero
    li   t0, 1
    slli t0, t0, 42             /* mstatus.MDT */
    csrc mstatus, t0
    csrsi 0x744, 8              /* mnstatus.NMIE */

    csrr a0, mhartid
    li   a1, DTB_ADDR
    la   a2, fw_info
    li   t0, FW_ADDR
    jr   t0

    .balign 8
fw_info:
    .dword 0x4942534f           /* magic "OSBI" */
    .dword 2                    /* version */
    .dword KERNEL_ADDR          /* next_addr */
    .dword 1                    /* next_mode: S */
    .dword FW_OPTIONS           /* options */
    .dword 0                    /* boot_hart */

    .org 0x3f00
rnmi_trap:
    csrr x9, mnepc
    csrr x11, mncause
    csrr x12, mnstatus
    li x3, 0xEC
    j .

    .org 0x3f80
rnmi_exc_trap:
    csrr x9, mepc
    csrr x11, mcause
    csrr x12, mtval
    li x3, 0xED
    j .
