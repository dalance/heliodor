#!/usr/bin/env bash
# Run the workloads (SIZE, default ref) of the given benchmarks under QEMU with
# the bbv plugin, LANES runspec instances at a time, and validate their outputs.
#
#   test/spec/profile.sh <out dir> [benchmark ...]    # default: every benchmark
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$(realpath -m "$1")"; shift
: "${LANES:=8}" "${SIZE:=ref}"
benches=("$@")
if [[ ${#benches[@]} -eq 0 ]]; then
  benches=(400.perlbench 401.bzip2 403.gcc 410.bwaves 416.gamess 429.mcf 433.milc
           434.zeusmp 435.gromacs 436.cactusADM 437.leslie3d 444.namd 445.gobmk
           447.dealII 450.soplex 453.povray 454.calculix 456.hmmer 458.sjeng
           459.GemsFDTD 462.libquantum 464.h264ref 465.tonto 470.lbm 471.omnetpp
           473.astar 481.wrf 482.sphinx3 483.xalancbmk)
fi
mkdir -p "$out/log"
export SPEC_BBV_DIR="$out" SPEC_RUN_ID="bbv.$$.$(date +%s)"
for ((l = 0; l < LANES; l++)); do
  lane=()
  for ((i = l; i < ${#benches[@]}; i += LANES)); do lane+=("${benches[i]}"); done
  [[ ${#lane[@]} -gt 0 ]] || continue
  "$here/spec.sh" --action=validate --size="$SIZE" --iterations=1 --nobuild "${lane[@]}" \
    > "$out/log/lane$l.log" 2>&1 &
done
wait
grep -hE '^(Success|Error):|Build errors' "$out"/log/lane*.log
