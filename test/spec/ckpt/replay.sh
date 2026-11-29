#!/usr/bin/env bash
# Replay one checkpoint on spike and check its end registers.
#
#   test/spec/ckpt/replay.sh <checkpoint dir> [work dir]
#
# Leaves image.bin and replay.elf in the work dir (default: the checkpoint
# dir). Exits 0 when the registers match.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
main="$(cd "$(git -C "$here" rev-parse --git-common-dir)/.." && pwd)"
ckpt="$(realpath "$1")"
work="$(realpath -m "${2:-$ckpt}")"
mkdir -p "$work"
tc="$main/toolchain"
python3 "$here/mkimage.py" "$ckpt" "$work/image.bin"
"$tc/elf/bin/riscv64-unknown-elf-gcc" -march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany \
  -O2 -nostdlib -nostartfiles -ffreestanding -fno-tree-loop-distribute-patterns \
  -T "$here/link.ld" -DIMAGE="\"$work/image.bin\"" \
  "$here/entry.S" "$here/replay.c" -o "$work/replay.elf"
exec "$tc/spike/bin/spike" --isa=rv64gc -m0x80000000:0x100000000 "$work/replay.elf"
