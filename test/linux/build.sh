#!/usr/bin/env bash
# Build a heliodor Linux boot image (OpenSBI + kernel + DTB + /init) into the
# test/hex/*.hex files the boot tests load — using ONE pinned linux-gnu
# toolchain (no elf-CC/linux-LD mix, no Kconfig workarounds; see README).
#
#   toolchain/fetch.sh linux && source toolchain/env.sh
#   test/linux/build.sh <variant>            # variant: linux | io | guest | uboot
#   KERNEL_SRC=/path/to/linux test/linux/build.sh linux   # use an existing tree
#
# Without KERNEL_SRC the kernel source is expected at test/linux/src/$KERNEL_TAG/
# (gitignored — fetch the kernel there yourself). Variants:
#  linux→the kernel on the AIA platform booted through OpenSBI: the base config
#  configs/kernel_base.config plus configs/kernel.frag, patches/linux-reri.patch
#  and drivers/heliodor-reri.c (see build_sbi_boot below); writes
#  test/hex/linux_rom.hex and linux_n{1,2,4}.hex.
#  io→the kernel with the IOMMU and the DMA engine, booted through OpenSBI like
#  linux: the base config plus configs/kernel_io.frag, patches/linux-dma.patch
#  and drivers/heliodor-dma.c, dmatest at boot; writes linux_rom.hex (the same
#  pre-stage) and linux_io_n{1,2}.hex.
#  guest→the linux kernel with the guest /init (init.c built with -DGUEST) for
#  the hypervisor guest: only the Image, which `make -C test/hv` embeds.
#  uboot→the linux kernel booted through OpenSBI and U-Boot (see build_uboot
#  below); writes linux_uboot_rom.hex and linux_uboot_n1.hex.
# JOBS caps the make jobs (default nproc).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
variant="${1:?usage: build.sh <linux|io|guest|uboot>}"

# The kernel release the images are built from.
KERNEL_TAG=v7.1

CC="${RISCV_LINUX_PREFIX:-riscv64-unknown-linux-gnu-}"
command -v "${CC}gcc" >/dev/null || { echo "need ${CC}gcc on PATH — source toolchain/env.sh"; exit 1; }

# ---- linux, io: OpenSBI fw_dynamic + ROM pre-stage --------------------------
# Called after the kernel build with its Image. DRAM: OpenSBI at 0x80000000,
# the kernel at 0x80200000 (its text_offset), the DTB at 0x80600000, past the
# kernel's image_size; OpenSBI grows the DTB in place. The ROM holds only
# test/linux/fw/opensbi_prestage.S.
OPENSBI_TAG=v1.9
# Clones OpenSBI at OPENSBI_TAG if needed, applies patches/opensbi-*.patch
# (idempotent) and builds fw_dynamic at 0x80000000 into <dir>/opensbi with
# configs/opensbi_defconfig (only the drivers the linux and io DTBs need).
build_opensbi() {
  local osrc="${OPENSBI_SRC:-$here/src/opensbi}"
  [ -d "$osrc" ] || git clone --depth 1 --branch "$OPENSBI_TAG" \
    https://github.com/riscv-software-src/opensbi.git "$osrc"
  [ "$(git -C "$osrc" describe --tags --exact-match 2>/dev/null)" = "$OPENSBI_TAG" ] || \
    { echo "OpenSBI at $osrc is not $OPENSBI_TAG"; exit 1; }
  for p in "$here"/patches/opensbi-*.patch; do
    [ -f "$p" ] || continue
    if ! patch -d "$osrc" -p1 -R -s -f --dry-run < "$p" >/dev/null 2>&1; then
      patch -d "$osrc" -p1 -N -s < "$p"
    fi
  done
  # PLATFORM_DEFCONFIG is a path under platform/generic/configs/.
  local defconfig
  defconfig="$(python3 -c 'import os, sys; print(os.path.relpath(*sys.argv[1:]))' \
    "$here/configs/opensbi_defconfig" "$osrc/platform/generic/configs")"
  rm -rf "$1/opensbi"
  mkdir -p "$1"
  make -C "$osrc" O="$1/opensbi" CROSS_COMPILE="$CC" PLATFORM=generic \
    PLATFORM_DEFCONFIG="$defconfig" \
    FW_DYNAMIC=y FW_JUMP=n FW_PAYLOAD=n FW_TEXT_START=0x80000000 -j"${JOBS:-$(nproc)}"
}
# build_sbi_boot <variant> <Image> <dts>:<name>...: one DRAM hex per DTB
# (test/hex/<name>.hex) and the pre-stage ROM hex (test/hex/linux_rom.hex,
# the same for every variant).
build_sbi_boot() {
  local v="$1" image="$2"
  shift 2
  local bd="$here/build/$v"
  local fw_addr=0x80000000 kernel_addr=0x80200000 dtb_addr=0x80600000
  build_opensbi "$bd"
  local sbi="$bd/opensbi/platform/generic/firmware/fw_dynamic.bin"

  for e in "$@"; do
    dtc -I dts -O dtb -o "$bd/${e#*:}.dtb" "$here/dts/${e%%:*}"
    python3 - "$sbi" "$fw_addr" "$image" "$kernel_addr" "$bd/${e#*:}.dtb" "$dtb_addr" \
      "$repo/test/hex/${e#*:}.hex" <<'PY'
import struct, sys
a = sys.argv[1:]
parts = [(open(a[i], "rb").read(), int(a[i + 1], 16)) for i in (0, 2, 4)]
end = max(addr + len(d) for d, addr in parts) - 0x80000000
buf = bytearray((end + 3) & ~3)
prev = 0
for d, addr in sorted(parts, key=lambda p: p[1]):
    off = addr - 0x80000000
    assert off >= prev, "overlapping DRAM parts"
    buf[off:off + len(d)] = d
    prev = off + len(d)
kimg = parts[1]
assert kimg[1] + struct.unpack_from("<Q", kimg[0], 16)[0] <= parts[2][1], "DTB inside the kernel's image_size"
with open(a[6], "w") as f:
    for i in range(0, len(buf), 4):
        f.write("%08x\n" % struct.unpack_from("<I", buf, i)[0])
print("wrote", a[6], len(buf) // 4, "words")
PY
  done

  "${CC}gcc" -nostdlib -nostartfiles -Ttext=0x0 -march=rv64imac_zicsr -mabi=lp64 \
    -DDTB_ADDR=$dtb_addr -DFW_ADDR=$fw_addr -DKERNEL_ADDR=$kernel_addr \
    -o "$bd/prestage.elf" "$here/fw/opensbi_prestage.S"
  "${CC}objcopy" -O binary "$bd/prestage.elf" "$bd/prestage.bin"
  python3 "$repo/test/c/bin2hex.py" "$bd/prestage.bin" "$repo/test/hex/linux_rom.hex"
  echo "== done: test/hex/linux_rom.hex and the DRAM images ${*#*:} =="
}

# ---- uboot: OpenSBI fw_dynamic -> U-Boot (S-mode) -> the linux kernel -------
# A one-off image, not a gate: the linux N=1 boot with U-Boot between OpenSBI
# and Linux. Takes the kernel Image of `build.sh linux` (build that first) and
# the linux_n1 DTB unchanged; U-Boot (UBOOT_TAG, qemu-riscv64_smode_defconfig plus
# configs/uboot.frag, cloned into src/u-boot/) gets the DTB from
# OpenSBI and runs `booti` on the Image already in DRAM. DRAM: OpenSBI at
# 0x80000000, the kernel at 0x80200000 (its text_offset, where booti leaves
# it), the DTB at 0x80600000, U-Boot at 0x80800000 with its early stack and
# malloc below; U-Boot relocates itself to the top of the memory node.
UBOOT_TAG=v2026.10
build_uboot() {
  local bd="$here/build/uboot" usrc="${UBOOT_SRC:-$here/src/u-boot}"
  local fw_addr=0x80000000 kernel_addr=0x80200000 dtb_addr=0x80600000 uboot_addr=0x80800000
  local image="$here/build/linux/kbuild/arch/riscv/boot/Image"
  [ -f "$image" ] || { echo "no linux kernel at $image: run build.sh linux first"; exit 1; }
  build_opensbi "$bd"
  local sbi="$bd/opensbi/platform/generic/firmware/fw_dynamic.bin"

  [ -d "$usrc" ] || git clone --depth 1 --branch "$UBOOT_TAG" \
    https://github.com/u-boot/u-boot.git "$usrc"
  [ "$(git -C "$usrc" describe --tags --exact-match 2>/dev/null)" = "$UBOOT_TAG" ] || \
    { echo "U-Boot at $usrc is not $UBOOT_TAG"; exit 1; }
  local ub="$bd/u-boot" frag="$here/configs/uboot.frag"
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" qemu-riscv64_smode_defconfig
  ( cd "$usrc" && scripts/kconfig/merge_config.sh -m -O "$ub" "$ub/.config" "$frag" )
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" olddefconfig
  grep -q "^CONFIG_TEXT_BASE=$uboot_addr$" "$ub/.config" || { echo "U-Boot TEXT_BASE is not $uboot_addr"; exit 1; }
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" -j"${JOBS:-$(nproc)}"

  dtc -I dts -O dtb -o "$bd/linux_n1.dtb" "$here/dts/linux_n1.dts"
  python3 - "$repo/test/hex/linux_uboot_n1.hex" "$ub/System.map" "$ub/.config" \
    "$sbi" "$fw_addr" "$image" "$kernel_addr" "$bd/linux_n1.dtb" "$dtb_addr" "$ub/u-boot.bin" "$uboot_addr" <<'PY'
import re, struct, sys
out, smap, cfg = sys.argv[1:4]
a = sys.argv[4:]
parts = [(open(a[i], "rb").read(), int(a[i + 1], 16)) for i in range(0, len(a), 2)]
sbi, kimg, dtb, ub = parts
# The memory node of the linux_n1 DTB; the page above it holds tohost.
mem_end = 0x80000000 + 0x1FFE000
syms = {}
for l in open(smap):
    v, _, n = l.split()
    syms[n] = int(v, 16)
conf = open(cfg).read()
sp = int(re.search(r"^CONFIG_CUSTOM_SYS_INIT_SP_ADDR=(\S+)", conf, re.M).group(1), 16)
malloc_f = int(re.search(r"^CONFIG_SYS_MALLOC_F_LEN=(\S+)", conf, re.M).group(1), 16)
assert kimg[1] + struct.unpack_from("<Q", kimg[0], 16)[0] <= dtb[1], "DTB inside the kernel's image_size"
# OpenSBI grows the DTB in place; 64 KiB covers its fixups. Below the early
# stack U-Boot carves the early malloc area and gd.
assert dtb[1] + len(dtb[0]) + 0x10000 <= sp - malloc_f - 0x10000, "U-Boot early stack over the DTB"
assert sp <= ub[1], "U-Boot early stack above its text"
ub_end = ub[1] + (syms["_end"] - syms["_start"])
assert syms["_start"] == ub[1], "U-Boot linked elsewhere"
assert ub_end <= mem_end - 0x800000, "U-Boot image where it relocates to"
end = max(addr + len(d) for d, addr in parts) - 0x80000000
buf = bytearray((end + 3) & ~3)
prev = 0
for d, addr in sorted(parts, key=lambda p: p[1]):
    off = addr - 0x80000000
    assert off >= prev, "overlapping DRAM parts"
    buf[off:off + len(d)] = d
    prev = off + len(d)
assert 0x80000000 + len(buf) <= mem_end, "image past the memory node"
with open(out, "w") as f:
    for i in range(0, len(buf), 4):
        f.write("%08x\n" % struct.unpack_from("<I", buf, i)[0])
print("wrote", out, len(buf) // 4, "words; U-Boot %#x..%#x (bin %d bytes)" % (ub[1], ub_end, len(ub[0])))
PY

  "${CC}gcc" -nostdlib -nostartfiles -Ttext=0x0 -march=rv64imac_zicsr -mabi=lp64 \
    -DDTB_ADDR=$dtb_addr -DFW_ADDR=$fw_addr -DKERNEL_ADDR=$uboot_addr \
    -o "$bd/prestage.elf" "$here/fw/opensbi_prestage.S"
  "${CC}objcopy" -O binary "$bd/prestage.elf" "$bd/prestage.bin"
  python3 "$repo/test/c/bin2hex.py" "$bd/prestage.bin" "$repo/test/hex/linux_uboot_rom.hex"
  echo "== done: test/hex/linux_uboot_rom.hex + linux_uboot_n1.hex =="
}
if [ "$variant" = uboot ]; then build_uboot; exit 0; fi

# ---- per-variant parameters -------------------------------------------------
# march note: binutils >= 2.38 requires `zicsr` to be explicit in -march for CSR
# instructions, so the init uses rv64imac_zicsr (rv64gcv already implies it).
# kpatch, kdrv and kfrag are the variant's kernel patch, out-of-tree driver
# (copied to <kernel>/drivers/<kdrv>) and config fragment: guest builds the
# linux kernel.
case "$variant" in
  linux) init=init.c; imarch=rv64gcv
         kpatch=linux-reri.patch; kdrv=misc/heliodor-reri.c; kfrag=kernel.frag ;;
  guest) init=init.c; imarch=rv64imac_zicsr; icflags=-DGUEST
         kpatch=linux-reri.patch; kdrv=misc/heliodor-reri.c; kfrag=kernel.frag ;;
  io)    init=init_io.c; imarch=rv64imafdc_zicsr
         kpatch=linux-dma.patch; kdrv=dma/heliodor-dma.c; kfrag=kernel_io.frag ;;
  *)     echo "unknown variant '$variant'"; exit 1 ;;
esac

KERNEL_SRC="${KERNEL_SRC:-$here/src/$KERNEL_TAG}"
[ -d "$KERNEL_SRC" ] || { echo "kernel source not found at $KERNEL_SRC (set KERNEL_SRC=...)"; exit 1; }

bd="$here/build/$variant"; mkdir -p "$bd"
echo "== variant $variant  kernel=$KERNEL_SRC  init=$init =="

# ---- 1. userspace /init + initramfs cpio ------------------------------------
# -mno-relax is REQUIRED for the -nostartfiles init: gp is uninitialised, so
# gp-relative relaxation of the static arrays would fault. (This is a genuine
# freestanding-binary flag, not a toolchain-version workaround.)
# GCC 16 rejects an ABI whose float registers the -march lacks.
case "$imarch" in rv64g*|rv64imafd*) iabi=lp64d ;; *) iabi=lp64 ;; esac
# The initramfs is a gen_init_cpio list, so it can hold /dev/console without
# root: without that node the kernel has no initial console and /init's
# output, including the reason of a failed check, is lost.
mkdir -p "$bd/initramfs"
"${CC}gcc" -nostdlib -nostartfiles -Ttext=0x10000 -march="$imarch" -mabi="$iabi" -O2 -mno-relax ${icflags:-} \
  -o "$bd/initramfs/init" "$here/init/$init"
cat > "$bd/initramfs.list" <<LIST
dir /dev 755 0 0
nod /dev/console 600 0 0 c 5 1
file /init $bd/initramfs/init 755 0 0
LIST

# ---- 2. kernel Image (single toolchain) -------------------------------------
# binutils >= 2.43 has RVV `as`, `ld -shared` for the vDSO, and ld >= 2.38 so
# Kconfig TOOLCHAIN_HAS_V auto-detects — no elf/linux mix, no LD override, no
# TOOLCHAIN_HAS_V LD-version patch (those were the old workarounds). The ONE
# remaining edit is disabling the getrandom vDSO: at -Os
# (CC_OPTIMIZE_FOR_SIZE) gcc turns the unaligned __builtin_memcpy accesses of
# lib/vdso/getrandom.c into calls to memcpy and memset, which the vDSO link
# rejects as dynamic relocations. -O2 inlines them; gate the vDSO off instead.
grep -q 'VDSO_GETRANDOM if HAVE_GENERIC_VDSO && 64BIT && BROKEN' "$KERNEL_SRC/arch/riscv/Kconfig" || \
  sed -i 's/select VDSO_GETRANDOM if HAVE_GENERIC_VDSO && 64BIT$/select VDSO_GETRANDOM if HAVE_GENERIC_VDSO \&\& 64BIT \&\& BROKEN/' \
    "$KERNEL_SRC/arch/riscv/Kconfig"

# The variant's kernel patch and out-of-tree driver (idempotent).
p="$here/patches/$kpatch"
if ! patch -d "$KERNEL_SRC" -p1 -R -s -f --dry-run < "$p" >/dev/null 2>&1; then
  patch -d "$KERNEL_SRC" -p1 -N -s < "$p"
fi
cmp -s "$here/drivers/${kdrv#*/}" "$KERNEL_SRC/drivers/$kdrv" || \
  cp "$here/drivers/${kdrv#*/}" "$KERNEL_SRC/drivers/$kdrv"

# Config: the committed base snapshot plus the variant's fragment.
mkdir -p "$bd/kbuild"
cp "$here/configs/kernel_base.config" "$bd/kbuild/.config"
"$KERNEL_SRC/scripts/kconfig/merge_config.sh" -m -O "$bd/kbuild" "$bd/kbuild/.config" \
  "$here/configs/$kfrag"
# Point the embedded initramfs at our cpio.
"$KERNEL_SRC/scripts/config" --file "$bd/kbuild/.config" \
  --set-str INITRAMFS_SOURCE "$bd/initramfs.list"
make -C "$KERNEL_SRC" ARCH=riscv CROSS_COMPILE="$CC" O="$bd/kbuild" olddefconfig
make -C "$KERNEL_SRC" ARCH=riscv CROSS_COMPILE="$CC" O="$bd/kbuild" -j"${JOBS:-$(nproc)}" Image

image="$bd/kbuild/arch/riscv/boot/Image"
if [ "$variant" = linux ] || [ "$variant" = guest ]; then
  for c in HOTPLUG_CPU SYSFS PERF_EVENTS RISCV_PMU_SBI HELIODOR_RERI HVC_RISCV_SBI RISCV_ISA_V; do
    grep -q "^CONFIG_$c=y" "$bd/kbuild/.config" || { echo "CONFIG_$c not set"; exit 1; }
  done
  if [ "$variant" = guest ]; then
    echo "== done: $image (make -C test/hv embeds it) =="
    exit 0
  fi
  build_sbi_boot linux "$image" linux_n1.dts:linux_n1 linux_n2.dts:linux_n2 linux_n4.dts:linux_n4
  exit 0
fi
if [ "$variant" = io ]; then
  for c in IOMMU_SUPPORT RISCV_IOMMU HELIODOR_DMA DMATEST HVC_RISCV_SBI; do
    grep -q "^CONFIG_$c=y" "$bd/kbuild/.config" || { echo "CONFIG_$c not set"; exit 1; }
  done
  build_sbi_boot io "$image" linux_io_n1.dts:linux_io_n1 linux_io_n2.dts:linux_io_n2
  exit 0
fi
