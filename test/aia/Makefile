# AIA directed tests: imsic.S (the IMSIC interrupt files and the Smaia/Ssaia
# CSRs, two harts), aplic.S (the APLIC, one hart) and guest.S (a guest
# interrupt file, one hart). Same flat layout as ../coh/ad.ld.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: imsic.hex aplic.hex guest.hex obs.hex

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

guest.elf: guest.S ../coh/ad.ld
	$(CC) $(CFLAGS) -T ../coh/ad.ld -o $@ guest.S

guest.hex: guest.elf
	$(OBJCOPY) -O binary $< guest.bin
	$(ELF2HEX) guest.bin $@

obs.elf: obs.S ../coh/ad.ld
	$(CC) $(CFLAGS) -T ../coh/ad.ld -o $@ obs.S

obs.hex: obs.elf
	$(OBJCOPY) -O binary $< obs.bin
	$(ELF2HEX) obs.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
