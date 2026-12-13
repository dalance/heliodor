#!/usr/bin/env bash
# Redraw the book's floorplan and layout figures from a finished run:
#
#   synth/orfs/ihp-sg13g2/images.sh <target>
#
# Reads the run that synth/orfs/run.sh left in the same staging directory and
# writes book/src/img/floorplan{,.ja}.svg and layout{,_macro,_cells}.png. The
# blending of the layout figures needs numpy and Pillow on the host.
set -euo pipefail

target=${1:?target}
root=$(cd "$(dirname "$0")/../../.." && pwd)
here="$root/synth/orfs/ihp-sg13g2"
image=${ORFS_IMAGE:-openroad/orfs:latest}
stage=${HELIODOR_ORFS_DIR:-$here/out}/$target
res=$stage/work/results/ihp-sg13g2/heliodor_$target/base
[ -f "$res/6_final.gds" ] || { echo "no finished run in $res" >&2; exit 2; }

cp -p "$here/floorplan.tcl" "$here/gds_image.py" "$stage/"
docker run --rm -u "$(id -u):$(id -g)" -v "$stage:$stage" -e HOME="$stage" \
    -w /OpenROAD-flow-scripts/flow "$image" bash -c "
        set -e
        source ../env.sh > /dev/null 2>&1
        FLOORPLAN_ODB=$res/6_final.odb FLOORPLAN_TILE=60 FLOORPLAN_OUT=$stage/floorplan.txt \
            openroad -no_init -exit $stage/floorplan.tcl
        # The lowest D-cache macro, and the tile with the most cell area.
        at=\$(awk '\$1 == \"die\" { u = \$6; t = \$7 }
            \$1 == \"macro\" && \$2 ~ /u_dc/ && (my == \"\" || \$4 < my) { mx = \$3; my = \$4 }
            \$1 == \"cells\" { a[\$2 \" \" \$3] += \$5 }
            END { for (k in a) if (a[k] > best) { best = a[k]; split(k, c) }
                  print mx / u, my / u, (c[1] + 0.5) * t / u, (c[2] + 0.5) * t / u }' $stage/floorplan.txt)
        python3 $stage/gds_image.py $res/6_final.gds platforms/ihp-sg13g2/sg13g2.lyp $stage \$at"
python3 "$here/floorplan.py" "$stage/floorplan.txt" "$root/book/src/img"
python3 "$here/layout.py" "$stage"
cp "$stage"/layout{,_macro,_cells}.png "$root/book/src/img/"
