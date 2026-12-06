/* Flat image at DRAM base: code at 0x80000000, tohost at 0x80003000 and
 * the descriptors from 0x80004000. Buffers live above 0x80020000. */
OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text : { *(.text.init) *(.text) }

  .tohost 0x80003000 : { *(.tohost) }
  .desc   0x80004000 : { *(.desc) }
}
