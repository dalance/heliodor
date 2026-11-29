#!/usr/bin/env bash
# runspec submit wrapper: run one workload under QEMU user mode.
#
# The guest sees an empty environment, a fixed AT_RANDOM, a 256 GiB address
# space (the user half of Sv39) and the host hidden by guest.c, so that a
# workload retires the same instruction stream on every run and every host,
# its addresses fit a Sv39 page table and glibc picks the routines it picks
# on the target's Linux. SPEC_SYSLOG=<dir> logs the syscalls of each workload
# to <dir>/<benchmark>.<pid>.
#
# With SPEC_BBV_DIR set it records basic-block vectors with the bbv plugin to
# $SPEC_BBV_DIR/<benchmark>/<n>; with SPEC_CKPT_DIR set it takes the
# checkpoints listed in $SPEC_CKPT_DIR/<benchmark>/<n>.points into
# $SPEC_CKPT_DIR/<benchmark>/<n>/. n counts the workloads of the run
# directory in the order runspec starts them, separately for each SPEC_RUN_ID.
set -euo pipefail
: "${QEMU:?}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
guest="$here/ckpt/libguest.so"
[[ -z "${SPEC_SYSLOG:-}" ]] ||
  guest+=",log=$SPEC_SYSLOG/$(basename "$(dirname "$(dirname "$PWD")")").$$"
run=(env -i "$QEMU" -cpu rv64 -R 0x4000000000 -seed 1 -plugin "$guest")
if [[ -z "${SPEC_BBV_DIR:-}${SPEC_CKPT_DIR:-}" ]]; then
  exec "${run[@]}" "$@"
fi
bench="$(basename "$(dirname "$(dirname "$PWD")")")"
c=".wl_n.${SPEC_RUN_ID:?}"
n="$(flock "$c" sh -c 'n=$(cat "$1" 2>/dev/null); n=${n:-0}; echo $((n + 1)) > "$1"; echo $n' _ "$c")"
if [[ -n "${SPEC_BBV_DIR:-}" ]]; then
  : "${SPEC_BBV_INTERVAL:=10000000}"
  out="$SPEC_BBV_DIR/$bench/$n"
  mkdir -p "$SPEC_BBV_DIR/$bench"
  printf '%s\n' "$PWD" "$*" > "$out.cmd"
  plugin="$(dirname "$(dirname "$QEMU")")/plugins/libbbv.so,interval=$SPEC_BBV_INTERVAL,outfile=$out"
else
  out="$SPEC_CKPT_DIR/$bench/$n"
  [[ -s "$out.points" ]] || exec "${run[@]}" "$@"
  mkdir -p "$out"
  plugin="$here/ckpt/libckpt.so,points=$out.points,out=$out"
fi
exec "${run[@]}" -plugin "$plugin" "$@"
