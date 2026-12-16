#!/usr/bin/env bash
# Post-route ECO of a core that synth/orfs/run.sh has routed: parasitics of the
# routed design (eco_rcx.tcl), hold and antenna repair on it (eco.tcl), then
# fill and GDS from the result.
#
#   [HELIODOR_PLATFORM=asap7] synth/orfs/eco.sh <target>
#
# Works in the staging directory of run.sh. The routed design before the first
# ECO is kept as 5_2_route_pre_eco.odb; a second run starts from the last ECO.
set -euo pipefail

target=${1:?target}
root=$(cd "$(dirname "$0")/../.." && pwd)
here="$root/synth/orfs"
image=${ORFS_IMAGE:-openroad/orfs:latest}
cores=${NUM_CORES:-1}
platform=${HELIODOR_PLATFORM:-ihp-sg13g2}

case "$target" in
    core_w2) w4=0 ;;
    core_w4) w4=1 ;;
    *) echo "unknown target $target" >&2; exit 2 ;;
esac

stage=${HELIODOR_ORFS_DIR:-$here/$platform/out}/$target
results=$stage/work/results/$platform/heliodor_$target/base
[ -f "$results/5_2_route.odb" ] || { echo "route $target with run.sh first" >&2; exit 2; }
rm -rf "$stage/eco"
mkdir -p "$stage/eco"
cp -p "$here/eco_rcx.tcl" "$here/eco.tcl" "$stage/"
flow=$(git -C "$root" rev-parse --short=12 HEAD)
git -C "$root" diff --quiet HEAD -- synth/orfs || flow+="+dirty"
printf '%s eco flow=%s\n' "$(date '+%F %T')" "$flow" >> "$stage/revisions.log"

orfs() {
    docker run --rm -u "$(id -u):$(id -g)" -v "$stage:$stage" -e HOME="$stage" \
        -w /OpenROAD-flow-scripts/flow "$image" bash -c "
            source ../env.sh > /dev/null 2>&1
            make DESIGN_CONFIG=$stage/config.mk WORK_HOME=$stage/work NUM_CORES=$cores \
                 HELIODOR_STAGE=$stage HELIODOR_PLATFORM=$platform \
                 HELIODOR_TARGET=$target HELIODOR_W4=$w4 $*"
}

orfs run RUN_SCRIPT="$stage/eco_rcx.tcl"
orfs run RUN_SCRIPT="$stage/eco.tcl"
[ -f "$results/5_2_route_pre_eco.odb" ] || mv "$results/5_2_route.odb" "$results/5_2_route_pre_eco.odb"
cp -p "$stage/eco/5_2_route.odb" "$results/5_2_route.odb"
# The do- targets run the stages without rebuilding what they depend on.
orfs do-5_3_fillcell do-5_route do-finish do-gds
