#!/usr/bin/env bash
# OpenROAD-flow-scripts run of one heliodor core on IHP SG13G2.
#
#   synth/orfs/run.sh <target> [make target...]
#
# Targets: core_w2, core_w4 (syn_core from synth/vivado, functional ports
# only, no L2). The make targets default to `synth`; ORFS stages follow
# (floorplan, place, cts, route, finish).
#
# Run after synth/orfs/fetch_sram.sh. The design comes from $HELIODOR_SRC
# (default: this tree), which must hold the `veryl build` output.
# heliodor_sram_1r1w and heliodor_sram_1r1w_wm are replaced by the macro-based
# modules in synth/orfs/rtl, and heliodor_clk_gate by the library's clock gate. Sources, macros and results are
# staged under $HELIODOR_ORFS_DIR/<target> (default $TMPDIR/heliodor_orfs),
# which must be visible to the ORFS container. ORFS runs from $ORFS_IMAGE with NUM_CORES
# threads (default 1).
set -euo pipefail

target=${1:?target}
shift
steps=("${@:-synth}")
root=$(cd "$(dirname "$0")/../.." && pwd)
here="$root/synth/orfs"
src=$(cd "${HELIODOR_SRC:-$root}" && pwd)
image=${ORFS_IMAGE:-openroad/orfs:latest}
cores=${NUM_CORES:-1}

case "$target" in
    core_w2) w4=0 ;;
    core_w4) w4=1 ;;
    *) echo "unknown target $target" >&2; exit 2 ;;
esac
[ -d "$here/macros/lef" ] || { echo "run synth/orfs/fetch_sram.sh first" >&2; exit 2; }

stage=${HELIODOR_ORFS_DIR:-${TMPDIR:-/tmp}/heliodor_orfs}/$target
mkdir -p "$stage/rtl"
rm -rf "$stage/macros"
cp -rp "$here/macros" "$stage/macros"
cp -p "$here/config.mk" "$here/constraint.sdc" "$here/pdn.tcl" "$here/global_connect.tcl" \
    "$here/macro_halo.tcl" "$here/macro_place.tcl" "$here/io_place.tcl" "$here/fastroute.tcl" "$stage/"

# The design sources plus the packages and the top that synth/vivado uses,
# with the SRAMs swapped for macros and the clock gate for its cell.
{
    grep '/src/' "$src/heliodor.f" \
        | grep -v -e '/src/core/common/sram_1r1w.sv$' -e '/src/core/common/sram_1r1w_wm.sv$' \
            -e '/src/core/common/clk_gate.sv$'
    printf '%s\n' "$src/tb/cfg_bad.sv" "$src/tb/cfg_w4_sb8.sv" \
        "$src/tb/tb_platform_pkg.sv" "$src/synth/vivado/syn_core.sv"
    printf "$here/rtl/%s.sv\\n" ram2p sram_1r1w clk_gate
} > "$stage/sources.in"
: > "$stage/files.f"
while read -r f; do
    rel=${f#"$src"/}
    rel=${rel#"$root"/}
    mkdir -p "$stage/rtl/$(dirname "$rel")"
    cp -p "$f" "$stage/rtl/$rel"
    echo "$stage/rtl/$rel" >> "$stage/files.f"
done < "$stage/sources.in"

docker run --rm -u "$(id -u):$(id -g)" -v "$stage:$stage" -e HOME="$stage" \
    -w /OpenROAD-flow-scripts/flow "$image" bash -c "
        source ../env.sh > /dev/null 2>&1
        make DESIGN_CONFIG=$stage/config.mk WORK_HOME=$stage/work NUM_CORES=$cores \
             HELIODOR_STAGE=$stage HELIODOR_TARGET=$target HELIODOR_W4=$w4 ${steps[*]}"
