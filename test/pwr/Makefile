# Power-management directed tests (2 harts): pwr_down2.hex from pwr_down.S,
# pwr_wake2.hex from pwr_wake.S.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy

CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: pwr_down2.hex pwr_wake2.hex

%2.elf: %.S pwr.ld
	$(CC) $(CFLAGS) -T pwr.ld -o $@ $<

%2.hex: %2.elf
	$(OBJCOPY) -O binary $< $*2.bin
	$(ELF2HEX) $*2.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
