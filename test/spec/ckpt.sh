#!/usr/bin/env bash
# Take the checkpoints of the simulation points that simpoints.sh picked: one
# per point, opening WARMUP instructions before the interval and spanning the
# warmup and the first LEN instructions of the interval. Reruns the ref
# workloads under QEMU, LANES runspec instances at a time, and writes
# <ckpt dir>/<benchmark>/<n>/<interval>/.
#
#   test/spec/ckpt.sh <profile dir> <ckpt dir> [benchmark ...]
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prof="$(realpath "$1")"; out="$(realpath -m "$2")"; shift 2
: "${LANES:=8}" "${INTERVAL:=10000000}" "${WARMUP:=10000000}" "${LEN:=$INTERVAL}"
benches=("$@")
if [[ ${#benches[@]} -eq 0 ]]; then
  for d in "$prof"/*/; do
    [[ "$(basename "$d")" == log ]] || benches+=("$(basename "$d")")
  done
fi
for b in "${benches[@]}"; do
  mkdir -p "$out/$b"
  for sp in "$prof/$b"/*.simpoints; do
    n="$(basename "$sp" .simpoints)"
    awk -v l="$INTERVAL" -v w="$WARMUP" -v m="$LEN" \
      '{ s = $1 * l - w; if (s < 0) s = 0; printf "%d %d %d\n", $1, s, $1 * l + m - s }' \
      "$sp" > "$out/$b/$n.points"
  done
done
mkdir -p "$out/log"
export SPEC_CKPT_DIR="$out" SPEC_RUN_ID="ckpt.$$.$(date +%s)"
for ((l = 0; l < LANES; l++)); do
  lane=()
  for ((i = l; i < ${#benches[@]}; i += LANES)); do lane+=("${benches[i]}"); done
  [[ ${#lane[@]} -gt 0 ]] || continue
  "$here/spec.sh" --action=validate --size=ref --iterations=1 --nobuild "${lane[@]}" \
    > "$out/log/lane$l.log" 2>&1 &
done
wait
grep -hE '^(Success|Error):|Build errors' "$out"/log/lane*.log
