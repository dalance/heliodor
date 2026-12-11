# Phase 11-H5.2b: bare-metal type-1 hypervisor + guest boot image.
#
# Produces (`make` or `make aia`):
#   hvfw_aia.hex     - minimal M-mode firmware (SoC firmware ROM)
#   hv_dram_aia.hex  - HS-mode hypervisor + guest flat DRAM image; the guest
#                      gets guest interrupt file 1 of the AIA platform
#
# GUEST_AIA is the guest payload to embed at host offset 0x600000
# (guest-physical 0x80200000): by default the 71s kernel with the guest
# /init, built by `test/linux/build.sh 71g`.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
OBJDUMP = riscv64-unknown-elf-objdump

FWFLAGS = -march=rv64imac_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
HVFLAGS = -march=rv64imac_h_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding \
          -O2 -fno-pic -mcmodel=medany -Wall
BIN2HEX = python3 ../c/bin2hex.py
MKHEX   = python3 mkhex.py

GUEST_AIA ?= ../linux/build/71g/kbuild/arch/riscv/boot/Image

all: aia

# ---- firmware, hypervisor and guest DTB (hv.c and hvfw.S with -DAIA: the
# guest gets guest interrupt file 1) ----
hvfw_aia.elf: hvfw.S hvfw.ld
	$(CC) $(FWFLAGS) -DAIA -T hvfw.ld -o $@ hvfw.S
hvfw_aia.hex: hvfw_aia.elf
	$(OBJCOPY) -O binary $< hvfw_aia.bin
	$(BIN2HEX) hvfw_aia.bin $@
hv_aia.elf: hv_start.S hv.c hv.ld
	$(CC) $(HVFLAGS) -DAIA -T hv.ld -o $@ hv_start.S hv.c
hv_aia.bin: hv_aia.elf
	$(OBJCOPY) -O binary $< hv_aia.bin
guest_aia.dtb: guest_aia.dts
	dtc -I dts -O dtb -o $@ $<

# ---- DRAM image: hypervisor @0, guest @0x600000, DTB @0x1400000 ----
# DTB host offset 0x1400000 == guest-physical 0x81000000 (GUEST_DTB_GPA in hv.c):
# the G-stage maps guest-phys G -> host (G + 0x400000).
hv_dram_aia.hex: hv_aia.bin $(GUEST_AIA) guest_aia.dtb
	$(MKHEX) $@ 0:hv_aia.bin 0x600000:$(GUEST_AIA) 0x1400000:guest_aia.dtb

aia: hvfw_aia.hex hv_dram_aia.hex

dump-hv: hv_aia.elf
	$(OBJDUMP) -d $<

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all aia clean dump-hv
