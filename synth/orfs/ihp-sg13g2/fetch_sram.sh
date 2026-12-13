#!/usr/bin/env bash
# Fetch the IHP SG13G2 SRAM macro views that the ORFS flow and the macro
# simulation models need into macros/ beside this script (gitignored). ORFS
# ships only the 1P macros; the 2P ones come from IHP-Open-PDK at a pinned
# commit.
set -euo pipefail

rev=${IHP_PDK_REV:-87d87d893bf6e0d61432e4ef22de8f9d616b31b0}
base=https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/$rev/ihp-sg13g2/libs.ref/sg13g2_sram
out=$(cd "$(dirname "$0")" && pwd)/macros
macros=(RM_IHPSG13_2P_256x32_c2_bm_bist RM_IHPSG13_2P_512x32_c2_bm_bist RM_IHPSG13_2P_1024x32_c2_bm_bist)

mkdir -p "$out"/{lef,lib,gds,verilog}
get() { curl -fsSL -o "$out/$2" "$base/$1"; }
for m in "${macros[@]}"; do
    get lef/$m.lef lef/$m.lef
    get gds/$m.gds gds/$m.gds
    get verilog/$m.v verilog/$m.v
    for c in slow_1p08V_125C typ_1p20V_25C fast_1p32V_m55C; do
        get lib/${m}_$c.lib lib/${m}_$c.lib
    done
done
get verilog/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v \
    verilog/RM_IHPSG13_2P_core_behavioral_bm_bist_ideal.v
echo "$rev" > "$out/REVISION"
