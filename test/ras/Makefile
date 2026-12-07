# RAS directed tests: rnmi.S (Smrnmi and Smdbltrp, one hart), laid out by
# rnmi.ld with the RNMI vectors at their reset-PC offsets.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: rnmi.hex

rnmi.elf: rnmi.S rnmi.ld
	$(CC) $(CFLAGS) -T rnmi.ld -o $@ rnmi.S

rnmi.hex: rnmi.elf
	$(OBJCOPY) -O binary $< rnmi.bin
	$(ELF2HEX) rnmi.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
