# RAS directed tests: rnmi.S (Smrnmi and Smdbltrp, one hart), laid out by
# rnmi.ld with the RNMI vectors at their reset-PC offsets; reri.c (the RERI
# error banks, reri.ld and reri_start.S), and reri_cosim.hex, its steps the
# spike co-simulation can follow; ecc.c (parity errors injected into the
# L1I, STLB and L2, with reri.ld and reri_start.S); ecctag.c (L2 tag word
# errors, the same); eccl1d.c (L1D data errors and poison, the same); eccclean.c (no record
# without a fault).
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
CFLAGS  = -march=rv64ima_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
CCFLAGS = $(CFLAGS) -mcmodel=medany -O2 -fno-builtin -fno-tree-loop-distribute-patterns
ELF2HEX = python3 ../c/bin2hex.py

all: rnmi.hex reri.hex reri_cosim.hex ecc.hex ecctag.hex eccl1d.hex eccclean.hex

rnmi.elf: rnmi.S rnmi.ld
	$(CC) $(CFLAGS) -T rnmi.ld -o $@ rnmi.S

reri.elf: reri.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -T reri.ld -o $@ reri_start.S reri.c

reri_cosim.elf: reri.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -DCOSIM -T reri.ld -o $@ reri_start.S reri.c

ecc.elf: ecc.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -march=rv64ima_zicsr_zifencei -T reri.ld -o $@ reri_start.S ecc.c

ecctag.elf: ecctag.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -T reri.ld -o $@ reri_start.S ecctag.c

eccl1d.elf: eccl1d.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -T reri.ld -o $@ reri_start.S eccl1d.c

eccclean.elf: eccclean.c reri_start.S reri.ld
	$(CC) $(CCFLAGS) -march=rv64ima_zicsr_zifencei -T reri.ld -o $@ reri_start.S eccclean.c

%.hex: %.elf
	$(OBJCOPY) -O binary $< $*.bin
	$(ELF2HEX) $*.bin $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
