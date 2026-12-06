# AIA directed tests: imsic.S (the IMSIC interrupt files and the Smaia/Ssaia
# CSRs, two harts) and aplic.S (the APLIC, one hart). Same flat layout as
# ../coh/ad.ld.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: imsic.hex aplic.hex

imsic.elf: imsic.S ../coh/ad.ld
	$(CC) $(CFLAGS) -T ../coh/ad.ld -o $@ imsic.S

imsic.hex: imsic.elf
	$(OBJCOPY) -O binary $< imsic.bin
	$(ELF2HEX) imsic.bin $@

aplic.elf: aplic.S ../coh/ad.ld
	$(CC) $(CFLAGS) -T ../coh/ad.ld -o $@ aplic.S

aplic.hex: aplic.elf
	$(OBJCOPY) -O binary $< aplic.bin
	$(ELF2HEX) aplic.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
