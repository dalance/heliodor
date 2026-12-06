# IOMMU directed test (tb/test_iommu.veryl): iommu.c drives the DMA engine
# through the IOMMU on one hart and builds the tables itself.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -mcmodel=medany -O2 -nostdlib \
          -nostartfiles -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns
ELF2HEX = python3 ../c/bin2hex.py

all: iommu.hex

iommu.elf: iommu.c start.S iommu.ld
	$(CC) $(CFLAGS) -T iommu.ld -o $@ start.S iommu.c

%.hex: %.elf
	$(OBJCOPY) -O binary $< $*.bin
	$(ELF2HEX) $*.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
