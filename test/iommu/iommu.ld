/* Flat image at DRAM base: code and data from 0x80000000, tohost at
 * 0x80010000, the stack below 0x80080000. The tables live from 0x80100000
 * and the buffers from 0x80200000; the program builds both. */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text : { *(.text.init) *(.text .text.*) }
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) }
  .data : { *(.data .data.* .sdata .sdata.*) }
  .bss : { _bss_start = .; *(.bss .bss.* .sbss .sbss.*) . = ALIGN(8); _bss_end = .; }
  ASSERT(. <= 0x80010000, "image overlaps tohost")
  .tohost 0x80010000 : { *(.tohost) }
  _stack_top = 0x80080000;
}
