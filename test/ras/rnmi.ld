/* Flat image at DRAM base for rnmi.S: code at 0x80000000, tohost at
 * 0x80003000, the RNMI interrupt and exception vectors at their reset-PC
 * offsets (soc_pkg::RNMI_IRQ_OFF, RNMI_EXC_OFF), data at 0x80004000, the
 * harness's RNMI doorbell at 0x80005000 and a page S and U cannot read at
 * 0x80006000. */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text : { *(.text.init) *(.text) }

  .tohost   0x80003000 : { *(.tohost) }
  .rnmi_irq 0x80003f00 : { *(.rnmi_irq) }
  .rnmi_exc 0x80003f80 : { *(.rnmi_exc) }
  .data     0x80004000 : { *(.data) }
  .doorbell 0x80005000 : { *(.doorbell) }
  .deny     0x80006000 : { *(.deny) }
}
