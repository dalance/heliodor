# A bare-metal type-1 hypervisor + guest Linux boot image.
#
# Produces (`make`):
#   hvfw.hex     - minimal M-mode firmware (SoC firmware ROM)
#   hv_dram.hex  - HS-mode hypervisor + guest flat DRAM image; the guest gets
#                  guest interrupt file 1 of the AIA platform
#
# GUEST is the guest payload to embed at host offset 0x600000
# (guest-physical 0x80200000): by default the `linux` kernel with the guest
# /init, built by `test/linux/build.sh guest`.
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
OBJDUMP = riscv64-unknown-elf-objdump

FWFLAGS = -march=rv64imac_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding
HVFLAGS = -march=rv64imac_h_zicsr -mabi=lp64 -nostdlib -nostartfiles -ffreestanding \
          -O2 -fno-pic -mcmodel=medany -Wall
BIN2HEX = python3 ../c/bin2hex.py
MKHEX   = python3 mkhex.py

GUEST ?= ../linux/build/guest/kbuild/arch/riscv/boot/Image

all: hvfw.hex hv_dram.hex

# ---- firmware, hypervisor and guest DTB ----
hvfw.elf: hvfw.S hvfw.ld
	$(CC) $(FWFLAGS) -T hvfw.ld -o $@ hvfw.S
hvfw.hex: hvfw.elf
	$(OBJCOPY) -O binary $< hvfw.bin
	$(BIN2HEX) hvfw.bin $@
hv.elf: hv_start.S hv.c hv.ld
	$(CC) $(HVFLAGS) -T hv.ld -o $@ hv_start.S hv.c
hv.bin: hv.elf
	$(OBJCOPY) -O binary $< hv.bin
guest.dtb: guest.dts
	dtc -I dts -O dtb -o $@ $<

# ---- DRAM image: hypervisor @0, guest @0x600000, DTB @0x1400000 ----
# DTB host offset 0x1400000 == guest-physical 0x81000000 (GUEST_DTB_GPA in hv.c):
# the G-stage maps guest-phys G -> host (G + 0x400000).
hv_dram.hex: hv.bin $(GUEST) guest.dtb
	$(MKHEX) $@ 0:hv.bin 0x600000:$(GUEST) 0x1400000:guest.dtb

dump-hv: hv.elf
	$(OBJDUMP) -d $<

clean:
	rm -f *.elf *.bin *.dtb hv_dram.hex

.PHONY: all clean dump-hv
