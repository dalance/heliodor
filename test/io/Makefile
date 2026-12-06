# I/O slave directed test: io_dma.S (two harts) against the tb's AXI master
# script (tb/test_io_slv.veryl). Same flat layout as ../coh/ad.ld.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: io_dma.hex

io_dma.elf: io_dma.S ../coh/ad.ld
	$(CC) $(CFLAGS) -T ../coh/ad.ld -o $@ io_dma.S

io_dma.hex: io_dma.elf
	$(OBJCOPY) -O binary $< io_dma.bin
	$(ELF2HEX) io_dma.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
