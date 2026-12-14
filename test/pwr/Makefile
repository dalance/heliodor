# Power-management directed tests: dc_flush2.hex (2 harts) from dc_flush.S.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy

CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: dc_flush2.hex

dc_flush2.elf: dc_flush.S pwr.ld
	$(CC) $(CFLAGS) -T pwr.ld -o $@ dc_flush.S

dc_flush2.hex: dc_flush2.elf
	$(OBJCOPY) -O binary $< dc_flush2.bin
	$(ELF2HEX) dc_flush2.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
