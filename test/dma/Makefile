# DMA engine directed tests (tb/test_dma.veryl): dma_ops.S (values, interrupts,
# errors), dma_coh.S (coherence, built for 2 and 4 harts) and dma_bw.S
# (bandwidth and latency).
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
ELF2HEX = python3 ../c/bin2hex.py

all: dma_ops.hex dma_coh2.hex dma_coh4.hex dma_bw.hex

dma_ops.elf: dma_ops.S dma.h dma_lib.S dma.ld
	$(CC) $(CFLAGS) -T dma.ld -o $@ dma_ops.S

dma_coh2.elf: dma_coh.S dma.h dma_lib.S dma.ld
	$(CC) $(CFLAGS) -DNHARTS=2 -T dma.ld -o $@ dma_coh.S

dma_coh4.elf: dma_coh.S dma.h dma_lib.S dma.ld
	$(CC) $(CFLAGS) -DNHARTS=4 -T dma.ld -o $@ dma_coh.S

dma_bw.elf: dma_bw.S dma.h dma_lib.S dma.ld
	$(CC) $(CFLAGS) -T dma.ld -o $@ dma_bw.S

%.hex: %.elf
	$(OBJCOPY) -O binary $< $*.bin
	$(ELF2HEX) $*.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
