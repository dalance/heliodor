# QEMU user-mode plugins of the SimPoint flow (see ckpt.c, nohwprobe.c).
QEMU ?= ../../../toolchain/qemu
CFLAGS ?= -O2 -Wall
GLIB = $$(pkg-config --cflags glib-2.0)

all: libckpt.so libnohwprobe.so

lib%.so: %.c
	$(CC) $(CFLAGS) -shared -fPIC -I$(QEMU)/include $(GLIB) -o $@ $< $$(pkg-config --libs glib-2.0)
