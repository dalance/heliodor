# The checkpoint plugin for QEMU user mode (see ckpt.c).
QEMU ?= ../../../toolchain/qemu
CFLAGS ?= -O2 -Wall

libckpt.so: ckpt.c
	$(CC) $(CFLAGS) -shared -fPIC -I$(QEMU)/include $$(pkg-config --cflags glib-2.0) -o $@ $< $$(pkg-config --libs glib-2.0)
