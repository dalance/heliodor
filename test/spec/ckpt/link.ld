OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text : { *(.text.init) *(.text .text.*) }
  . = ALIGN(4096);
  .tohost : { *(.tohost) }
  .data : { *(.rodata .rodata.* .srodata .srodata.* .data .data.* .sdata .sdata.*) }
  .bss : { *(.sbss .sbss.* .bss .bss.* COMMON) }
  . = ALIGN(16);
  . += 0x4000;
  stack_top = .;
  . = 0x80100000;
  .image : { *(.image) }
}
