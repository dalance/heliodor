#!/usr/bin/env bash
# runspec submit wrapper: run one workload under QEMU user mode. With
# SPEC_BBV_DIR set it also records basic-block vectors with the bbv plugin, to
# $SPEC_BBV_DIR/<benchmark>/<n>, n counting the workloads of the run directory
# in the order runspec starts them.
set -euo pipefail
: "${QEMU:?}"
[[ -n "${SPEC_BBV_DIR:-}" ]] || exec "$QEMU" "$@"
: "${SPEC_BBV_INTERVAL:=10000000}"
plugins="$(dirname "$(dirname "$QEMU")")/plugins"
bench="$(basename "$(dirname "$(dirname "$PWD")")")"
mkdir -p "$SPEC_BBV_DIR/$bench"
n="$(flock .bbv_n sh -c 'n=$(cat .bbv_n 2>/dev/null); n=${n:-0}; echo $((n + 1)) > .bbv_n; echo $n')"
out="$SPEC_BBV_DIR/$bench/$n"
printf '%s\n' "$PWD" "$*" > "$out.cmd"
exec "$QEMU" -plugin "$plugins/libbbv.so,interval=$SPEC_BBV_INTERVAL,outfile=$out" "$@"
