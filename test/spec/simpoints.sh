#!/usr/bin/env bash
# Pick the simulation points of every workload profiled by profile.sh with
# SimPoint 3.2 (its defaults: 15 random dimensions, BIC threshold 0.9).
# Writes <n>.simpoints, <n>.weights and <n>.intervals (the workload's length
# in intervals) next to each <n>.0.bb.
#
#   test/spec/simpoints.sh <profile out dir>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
main="$(cd "$(git -C "$here" rev-parse --git-common-dir)/.." && pwd)"
sp="$here/../../toolchain/simpoint/bin/simpoint"
[[ -x "$sp" ]] || sp="$main/toolchain/simpoint/bin/simpoint"
: "${MAXK:=30}" "${JOBS:=8}"
export sp MAXK
printf '%s\0' "$1"/*/*.0.bb | xargs -0 -P "$JOBS" -I{} sh -c '
  n="${1%.0.bb}"
  "$sp" -loadFVFile "$1" -maxK "$MAXK" -saveSimpoints "$n.simpoints" \
    -saveSimpointWeights "$n.weights" > "$n.simpoint.log" 2>&1 &&
  grep -c "^T" "$1" > "$n.intervals"' _ {}
