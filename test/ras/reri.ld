/* Flat image at DRAM base for reri.c: start-up at 0x80000000, the RNMI
 * interrupt and exception vectors at their reset-PC offsets
 * (soc_pkg::RNMI_IRQ_OFF, RNMI_EXC_OFF), the rest of the program from
 * 0x80004000, tohost at 0x80010000 and the stack below 0x80080000. */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  ASSERT(. <= 0x80003f00, "start-up overlaps the RNMI vectors")
  .rnmi_irq 0x80003f00 : { *(.rnmi_irq) }
  .rnmi_exc 0x80003f80 : { *(.rnmi_exc) }
  . = 0x80004000;
  .text : { *(.text .text.*) }
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) }
  .data : { *(.data .data.* .sdata .sdata.*) }
  .bss : { _bss_start = .; *(.bss .bss.* .sbss .sbss.*) . = ALIGN(8); _bss_end = .; }
  . = ALIGN(4096);
  .pt : { *(.pt) }
  ASSERT(. <= 0x80010000, "image overlaps tohost")
  .tohost 0x80010000 : { *(.tohost) }
  _stack_top = 0x80080000;
}
