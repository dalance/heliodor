#!/usr/bin/env bash
# Build a heliodor Linux boot image (firmware + kernel + DTB + /init) into the
# test/hex/*.hex files the boot tests load — using ONE pinned linux-gnu
# toolchain (no elf-CC/linux-LD mix, no Kconfig workarounds; see README).
#
#   toolchain/fetch.sh linux && source toolchain/env.sh
#   test/linux/build.sh <variant>            # variant: 515 | 71 | 71v | 71io | 71s | 71g | 71u
#   KERNEL_SRC=/path/to/linux test/linux/build.sh 71v   # use an existing tree
#
# Without KERNEL_SRC the kernel source is expected at test/linux/src/<variant>/
# (gitignored — fetch the matching kernel version there yourself; versions:
#  515→v5.15, 71→v7.1, 71v→v7.1 + CONFIG_RISCV_ISA_V,
#  71io→v7.1 on the AIA platform with the IOMMU and the DMA engine booted
#  through OpenSBI like 71s: the 71v config without V plus
#  configs/heliodor_kernel_71io.frag, the patches/71io-*.patch kernel patches
#  and drivers/heliodor-dma.c, dmatest at boot, 71s→v7.1 on the AIA
#  platform booted through OpenSBI: the 71v config plus
#  configs/heliodor_kernel_71s.frag, the patches/71s-*.patch kernel patches
#  and drivers/heliodor-reri.c (see build_sbi_boot below), 71g→the 71s kernel
#  with the guest /init (linux_init_71s.c built with -DGUEST) for the
#  hypervisor guest: only the Image, which `make -C test/hv aia` embeds,
#  71u→the 71s kernel booted through OpenSBI and U-Boot (see build_71u
#  below)). JOBS caps the make jobs (default nproc).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
variant="${1:?usage: build.sh <515|71|71v|71io|71s|71g|71u>}"

CC="${RISCV_LINUX_PREFIX:-riscv64-unknown-linux-gnu-}"
command -v "${CC}gcc" >/dev/null || { echo "need ${CC}gcc on PATH — source toolchain/env.sh"; exit 1; }

# ---- 71s, 71io: OpenSBI fw_dynamic + ROM pre-stage ---------------------------
# Called after the kernel build with its Image. DRAM: OpenSBI at 0x80000000,
# the kernel at 0x80200000 (its text_offset), the DTB at 0x80600000, past the
# kernel's image_size; OpenSBI grows the DTB in place. The ROM holds only
# test/linux/fw/opensbi_prestage.S.
OPENSBI_TAG=v1.9
# Clones OpenSBI at OPENSBI_TAG if needed, applies patches/opensbi-*.patch
# (idempotent) and builds fw_dynamic at 0x80000000 into <dir>/opensbi with
# configs/heliodor_opensbi_defconfig (only the drivers the 71s and 71io DTBs
# need).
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
    "$here/configs/heliodor_opensbi_defconfig" "$osrc/platform/generic/configs")"
  rm -rf "$1/opensbi"
  mkdir -p "$1"
  make -C "$osrc" O="$1/opensbi" CROSS_COMPILE="$CC" PLATFORM=generic \
    PLATFORM_DEFCONFIG="$defconfig" \
    FW_DYNAMIC=y FW_JUMP=n FW_PAYLOAD=n FW_TEXT_START=0x80000000 -j"${JOBS:-$(nproc)}"
}
# build_sbi_boot <variant> <Image> <dts>:<name>...: one DRAM hex per DTB
# (test/hex/linux_dram_<name>.hex) and the pre-stage ROM hex
# (test/hex/linux_boot_fw_<variant>.hex).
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
      "$repo/test/hex/linux_dram_${e#*:}.hex" <<'PY'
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
  python3 "$repo/test/c/bin2hex.py" "$bd/prestage.bin" "$repo/test/hex/linux_boot_fw_$v.hex"
  echo "== done: test/hex/linux_boot_fw_$v.hex + linux_dram_$v*.hex =="
}

# ---- 71u: OpenSBI fw_dynamic -> U-Boot (S-mode) -> the 71s kernel -----------
# A one-off image, not a gate: the 71s boot with U-Boot between OpenSBI and
# Linux. Takes the kernel Image of `build.sh 71s` (build that first) and the
# 71s DTB unchanged; U-Boot (UBOOT_TAG, qemu-riscv64_smode_defconfig plus
# configs/heliodor_uboot_71u.frag, cloned into src/u-boot/) gets the DTB from
# OpenSBI and runs `booti` on the Image already in DRAM. DRAM: OpenSBI at
# 0x80000000, the kernel at 0x80200000 (its text_offset, where booti leaves
# it), the DTB at 0x80600000, U-Boot at 0x80800000 with its early stack and
# malloc below; U-Boot relocates itself to the top of the memory node.
UBOOT_TAG=v2026.10
build_71u() {
  local bd="$here/build/71u" usrc="${UBOOT_SRC:-$here/src/u-boot}"
  local fw_addr=0x80000000 kernel_addr=0x80200000 dtb_addr=0x80600000 uboot_addr=0x80800000
  local image="$here/build/71s/kbuild/arch/riscv/boot/Image"
  [ -f "$image" ] || { echo "no 71s kernel at $image: run build.sh 71s first"; exit 1; }
  build_opensbi "$bd"
  local sbi="$bd/opensbi/platform/generic/firmware/fw_dynamic.bin"

  [ -d "$usrc" ] || git clone --depth 1 --branch "$UBOOT_TAG" \
    https://github.com/u-boot/u-boot.git "$usrc"
  [ "$(git -C "$usrc" describe --tags --exact-match 2>/dev/null)" = "$UBOOT_TAG" ] || \
    { echo "U-Boot at $usrc is not $UBOOT_TAG"; exit 1; }
  local ub="$bd/u-boot" frag="$here/configs/heliodor_uboot_71u.frag"
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" qemu-riscv64_smode_defconfig
  ( cd "$usrc" && scripts/kconfig/merge_config.sh -m -O "$ub" "$ub/.config" "$frag" )
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" olddefconfig
  grep -q "^CONFIG_TEXT_BASE=$uboot_addr$" "$ub/.config" || { echo "U-Boot TEXT_BASE is not $uboot_addr"; exit 1; }
  make -C "$usrc" O="$ub" CROSS_COMPILE="$CC" -j"${JOBS:-$(nproc)}"

  dtc -I dts -O dtb -o "$bd/71u.dtb" "$here/dts/heliodor_71s.dts"
  python3 - "$repo/test/hex/linux_dram_71u.hex" "$ub/System.map" "$ub/.config" \
    "$sbi" "$fw_addr" "$image" "$kernel_addr" "$bd/71u.dtb" "$dtb_addr" "$ub/u-boot.bin" "$uboot_addr" <<'PY'
import re, struct, sys
out, smap, cfg = sys.argv[1:4]
a = sys.argv[4:]
parts = [(open(a[i], "rb").read(), int(a[i + 1], 16)) for i in range(0, len(a), 2)]
sbi, kimg, dtb, ub = parts
# The memory node of the 71s DTB; the page above it holds tohost.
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
  python3 "$repo/test/c/bin2hex.py" "$bd/prestage.bin" "$repo/test/hex/linux_boot_fw_71u.hex"
  echo "== done: test/hex/linux_boot_fw_71u.hex + linux_dram_71u.hex =="
}
if [ "$variant" = 71u ]; then build_71u; exit 0; fi

# ---- per-variant parameters -------------------------------------------------
# march note: binutils >= 2.38 requires `zicsr` to be explicit in -march for CSR
# instructions, so the firmware/init use rv64imac_zicsr (rv64gcv already implies it).
case "$variant" in
  515) ksrc=v5.15; dts=heliodor.dts;     init=linux_init.c;     imarch=rv64imac_zicsr; fwdef="";                          dtb_addr=0x80AB9000 ;;
  71)  ksrc=v7.1;  dts=heliodor_71.dts;  init=linux_init.c;     imarch=rv64imac_zicsr; fwdef="-DRVA23_MENVCFG -DRVA23_ADUE"; dtb_addr=0x80300000 ;;
  71v) ksrc=v7.1;  dts=heliodor_71v.dts; init=linux_init_vec.c; imarch=rv64gcv;        fwdef="-DRVA23_MENVCFG -DRVA23_ADUE"; dtb_addr=0x80300000 ;;
  71s) ksrc=v7.1;  dts=heliodor_71s.dts; init=linux_init_71s.c; imarch=rv64gcv
        base_snap=heliodor_kernel_71v.config ;;
  71g) ksrc=v7.1;  dts=../../hv/guest_aia.dts; init=linux_init_71s.c; imarch=rv64imac_zicsr; icflags=-DGUEST
        base_snap=heliodor_kernel_71v.config; kvar=71s ;;
  71io) ksrc=v7.1; dts=heliodor_71io.dts; init=linux_init_dmatest.c; imarch=rv64imafdc_zicsr
        base_snap=heliodor_kernel_71v.config ;;
  *)   echo "unknown variant '$variant'"; exit 1 ;;
esac

# kvar names the patches, drivers and fragment: 71g builds the 71s kernel.
kvar="${kvar:-$variant}"
KERNEL_SRC="${KERNEL_SRC:-$here/src/$ksrc}"
[ -d "$KERNEL_SRC" ] || { echo "kernel source not found at $KERNEL_SRC (set KERNEL_SRC=...)"; exit 1; }

bd="$here/build/$variant"; mkdir -p "$bd"
echo "== variant $variant  kernel=$KERNEL_SRC  dts=$dts  init=$init =="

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

# Kernel patches and out-of-tree sources of the variant (idempotent).
for p in "$here"/patches/"$kvar"-*.patch; do
  [ -f "$p" ] || continue
  if ! patch -d "$KERNEL_SRC" -p1 -R -s -f --dry-run < "$p" >/dev/null 2>&1; then
    patch -d "$KERNEL_SRC" -p1 -N -s < "$p"
  fi
done
if [ "$variant" = 71io ]; then
  cp "$here/drivers/heliodor-dma.c" "$KERNEL_SRC/drivers/dma/heliodor-dma.c"
fi
if [ "$kvar" = 71s ]; then
  cmp -s "$here/drivers/heliodor-reri.c" "$KERNEL_SRC/drivers/misc/heliodor-reri.c" || \
    cp "$here/drivers/heliodor-reri.c" "$KERNEL_SRC/drivers/misc/heliodor-reri.c"
fi

# Config: a committed full snapshot (configs/heliodor_kernel_<variant>.config) if
# present (e.g. 71v with V enabled), or a base snapshot of another variant plus
# configs/heliodor_kernel_<variant>.frag, else defconfig + a fragment.
snap="$here/configs/heliodor_kernel_${variant}.config"
mkdir -p "$bd/kbuild"
if [ -f "$snap" ]; then
  cp "$snap" "$bd/kbuild/.config"
elif [ -n "${base_snap:-}" ]; then
  cp "$here/configs/$base_snap" "$bd/kbuild/.config"
  "$KERNEL_SRC/scripts/kconfig/merge_config.sh" -m -O "$bd/kbuild" "$bd/kbuild/.config" \
    "$here/configs/heliodor_kernel_${kvar}.frag"
else
  make -C "$KERNEL_SRC" ARCH=riscv CROSS_COMPILE="$CC" O="$bd/kbuild" defconfig
  [ -f "$here/configs/heliodor_kernel.frag" ] && \
    "$KERNEL_SRC/scripts/kconfig/merge_config.sh" -O "$bd/kbuild" "$bd/kbuild/.config" "$here/configs/heliodor_kernel.frag"
fi
# Point the embedded initramfs at our cpio.
"$KERNEL_SRC/scripts/config" --file "$bd/kbuild/.config" \
  --set-str INITRAMFS_SOURCE "$bd/initramfs.list"
make -C "$KERNEL_SRC" ARCH=riscv CROSS_COMPILE="$CC" O="$bd/kbuild" olddefconfig
make -C "$KERNEL_SRC" ARCH=riscv CROSS_COMPILE="$CC" O="$bd/kbuild" -j"${JOBS:-$(nproc)}" Image
[ "$variant" != 71v ] || grep -q 'CONFIG_RISCV_ISA_V=y' "$bd/kbuild/.config" || echo "WARNING: CONFIG_RISCV_ISA_V not set"

image="$bd/kbuild/arch/riscv/boot/Image"
if [ "$kvar" = 71s ]; then
  for c in HOTPLUG_CPU SYSFS PERF_EVENTS RISCV_PMU_SBI HELIODOR_RERI HVC_RISCV_SBI RISCV_ISA_V; do
    grep -q "^CONFIG_$c=y" "$bd/kbuild/.config" || { echo "CONFIG_$c not set"; exit 1; }
  done
  if [ "$variant" = 71g ]; then
    echo "== done: $image (make -C test/hv aia embeds it) =="
    exit 0
  fi
  build_sbi_boot 71s "$image" heliodor_71s.dts:71s heliodor_71s_2hart.dts:71s_2hart heliodor_71s_4hart.dts:71s_4hart
  exit 0
fi
if [ "$variant" = 71io ]; then
  for c in IOMMU_SUPPORT RISCV_IOMMU HELIODOR_DMA DMATEST HVC_RISCV_SBI; do
    grep -q "^CONFIG_$c=y" "$bd/kbuild/.config" || { echo "CONFIG_$c not set"; exit 1; }
  done
  build_sbi_boot 71io "$image" heliodor_71io.dts:71io heliodor_71io_2hart.dts:71io_2hart
  exit 0
fi
# hart_lottery: System.map holds a virtual address on a VA-mapped kernel; the
# firmware needs the physical address (PA = VA - PAGE_OFFSET + DRAM_BASE).
hl="$(awk '/ hart_lottery$/{print $1}' "$bd/kbuild/System.map" | head -1)"
case "$hl" in
  ffffffff8*) hart_lottery="$(printf '0x%x' $(( 0x$hl - 0xffffffff80000000 + 0x80000000 )))" ;;
  *)          hart_lottery="0x$hl" ;;
esac
echo "hart_lottery VA=$hl -> PA=$hart_lottery"

# ---- 3. DTB ------------------------------------------------------------------
dtc -I dts -O dtb -o "$bd/heliodor.dtb" "$here/dts/$dts"

# ---- 4. firmware hex ---------------------------------------------------------
"${CC}gcc" -nostdlib -nostartfiles -Ttext=0x0 -march=rv64imac_zicsr -mabi=lp64 \
  -DDTB_ADDR=$dtb_addr -DHART_LOTTERY_PA=$hart_lottery $fwdef \
  -o "$bd/fw.elf" "$here/fw/linux_boot_fw.S"
"${CC}objcopy" -O binary "$bd/fw.elf" "$bd/fw.bin"
python3 "$repo/test/c/bin2hex.py" "$bd/fw.bin" "$repo/test/hex/linux_boot_fw_$variant.hex"

# ---- 5. combined kernel + DTB DRAM hex --------------------------------------
python3 - "$image" "$bd/heliodor.dtb" "$dtb_addr" "$repo/test/hex/linux_dram_$variant.hex" <<'PY'
import struct, sys
image, dtb, dtb_addr, out = sys.argv[1], sys.argv[2], int(sys.argv[3], 16), sys.argv[4]
img = open(image, "rb").read(); d = open(dtb, "rb").read()
off = dtb_addr - 0x80000000
buf = bytearray(off + len(d)); buf[:len(img)] = img; buf[off:off + len(d)] = d
assert struct.unpack_from(">I", buf, off)[0] == 0xd00dfeed, "DTB magic mismatch"
if len(buf) % 4:                       # pad up to a word boundary
    buf += b"\x00" * (4 - len(buf) % 4)
with open(out, "w") as f:
    for i in range(0, len(buf), 4):
        f.write("%08x\n" % struct.unpack_from("<I", buf, i)[0])
print("wrote", out, len(buf) // 4, "words")
PY
echo "== done: test/hex/linux_boot_fw_$variant.hex + linux_dram_$variant.hex =="
