# IOMMU directed test (tb/test_iommu.veryl): iommu.c drives the DMA engine
# through the IOMMU on one hart and builds the tables itself. iommu_bw.c
# measures bandwidth and latency through the IOMMU (iommu_bw_bare.hex runs
# its Bare cases on a SoC without the IOMMU).
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -mcmodel=medany -O2 -nostdlib \
          -nostartfiles -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns
ELF2HEX = python3 ../c/bin2hex.py

all: iommu.hex iommu_bw.hex iommu_bw_bare.hex

iommu.elf: iommu.c start.S iommu.ld
	$(CC) $(CFLAGS) -T iommu.ld -o $@ start.S iommu.c

iommu_bw.elf: iommu_bw.c start.S iommu.ld
	$(CC) $(CFLAGS) -T iommu.ld -o $@ start.S iommu_bw.c

iommu_bw_bare.elf: iommu_bw.c start.S iommu.ld
	$(CC) $(CFLAGS) -DNO_IOMMU -T iommu.ld -o $@ start.S iommu_bw.c

%.hex: %.elf
	$(OBJCOPY) -O binary $< $*.bin
	$(ELF2HEX) $*.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
