#!/usr/bin/env bash
# OpenROAD-flow-scripts run of one heliodor core.
#
#   [HELIODOR_PLATFORM=asap7] synth/orfs/run.sh <target> [make target...]
#
# Targets: core_w2, core_w4 (syn_core from synth/vivado, functional ports
# only, no L2). The make targets default to `synth`; ORFS stages follow
# (floorplan, place, cts, route, finish).
#
# The platform is ihp-sg13g2 (default) or asap7, each with its settings and
# scripts in synth/orfs/<platform>. IHP SG13G2 takes its SRAM macros from
# synth/orfs/ihp-sg13g2/fetch_sram.sh, run first; ASAP7 generates them with
# FakeRAM2.0. The design comes from $HELIODOR_SRC (default: this tree), which
# must hold the `veryl build` output. heliodor_sram_1r1w and
# heliodor_sram_1r1w_wm are replaced by the macro-based modules in
# synth/orfs/rtl, and heliodor_clk_gate by the platform's clock gate cell.
# Sources, macros and results are staged under $HELIODOR_ORFS_DIR/<target>
# (default synth/orfs/<platform>/out), which must be visible to the ORFS
# container. ORFS runs from $ORFS_IMAGE with NUM_CORES
# threads (default 1). Each run appends the commits of the design and of this
# flow to revisions.log there; a design without its git tree (an archive) is
# named by $HELIODOR_SRC_REV.
set -euo pipefail

target=${1:?target}
shift
steps=("${@:-synth}")
root=$(cd "$(dirname "$0")/../.." && pwd)
here="$root/synth/orfs"
src=$(cd "${HELIODOR_SRC:-$root}" && pwd)
image=${ORFS_IMAGE:-openroad/orfs:latest}
cores=${NUM_CORES:-1}
platform=${HELIODOR_PLATFORM:-ihp-sg13g2}

case "$target" in
    core_w2) w4=0 ;;
    core_w4) w4=1 ;;
    *) echo "unknown target $target" >&2; exit 2 ;;
esac
case "$platform" in
    ihp-sg13g2|asap7) ;;
    *) echo "unknown platform $platform" >&2; exit 2 ;;
esac
plat="$here/$platform"
[ "$platform" != ihp-sg13g2 ] || [ -d "$plat/macros/lef" ] ||
    { echo "run $plat/fetch_sram.sh first" >&2; exit 2; }
stage=${HELIODOR_ORFS_DIR:-$plat/out}/$target
mkdir -p "$stage/rtl"
# A commit, with "+dirty" when the paths under it differ from it.
rev() {
    local c
    [ "$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)" = "$1" ] || return 1
    c=$(git -C "$1" rev-parse --short=12 HEAD)
    git -C "$1" diff --quiet HEAD -- "${@:2}" || c+="+dirty"
    echo "$c"
}
printf '%s rtl=%s flow=%s platform=%s steps=%s\n' "$(date '+%F %T')" \
    "$(rev "$src" src synth/vivado tb || echo "${HELIODOR_SRC_REV:-unknown}")" \
    "$(rev "$root" synth/orfs)" "$platform" "${steps[*]}" >> "$stage/revisions.log"
cp -p "$here/config.mk" "$here/constraint.sdc" "$here/macro_halo.tcl" "$here/io_place.tcl" \
    "$plat/platform.mk" "$plat"/*.tcl "$stage/"
if [ "$platform" = ihp-sg13g2 ]; then
    rm -rf "$stage/macros"
    cp -rp "$plat/macros" "$stage/macros"
else
    # Replace only the views that changed, or make sees newer libraries and
    # synthesizes again. FakeRAM2.0 keeps some pins in a set, so their order
    # follows the hash seed.
    cp -p "$plat/fakeram.py" "$stage/"
    rm -rf "$stage/macros.new"
    docker run --rm -u "$(id -u):$(id -g)" -v "$stage:$stage" -e PYTHONHASHSEED=0 "$image" \
        python3 "$stage/fakeram.py" "$stage/macros.new"
    rsync -r --checksum --delete "$stage/macros.new/" "$stage/macros/"
    rm -rf "$stage/macros.new"
fi

# The design sources plus the packages and the top that synth/vivado uses,
# with the SRAMs swapped for macros and the clock gate for its cell.
{
    grep '/src/' "$src/heliodor.f" \
        | grep -v -e '/src/core/common/sram_1r1w.sv$' -e '/src/core/common/sram_1r1w_wm.sv$' \
            -e '/src/core/common/clk_gate.sv$'
    printf '%s\n' "$src/tb/cfg_bad.sv" "$src/tb/cfg_w4_sb8.sv" \
        "$src/tb/tb_platform_pkg.sv" "$src/synth/vivado/syn_core.sv"
    printf '%s\n' "$here/rtl/ram2p.sv" "$plat/ram2p.sv" "$here/rtl/sram_1r1w.sv" "$plat/clk_gate.sv"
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
             HELIODOR_STAGE=$stage HELIODOR_PLATFORM=$platform HELIODOR_TARGET=$target \
             HELIODOR_W4=$w4 ${steps[*]}"
