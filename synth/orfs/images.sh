#!/usr/bin/env bash
# Redraw the book's floorplan and layout figures from a finished run:
#
#   [HELIODOR_PLATFORM=asap7] synth/orfs/images.sh <target>
#
# Reads the run that synth/orfs/run.sh left in the same staging directory and
# writes book/src/img/floorplan<suffix>{,.ja}.svg and the layout figures that
# <platform>/images.json lists, as <figure><suffix>.png. The blending of the
# layout figures needs numpy and Pillow on the host.
set -euo pipefail

target=${1:?target}
root=$(cd "$(dirname "$0")/../.." && pwd)
here="$root/synth/orfs"
image=${ORFS_IMAGE:-openroad/orfs:latest}
platform=${HELIODOR_PLATFORM:-ihp-sg13g2}
conf="$here/$platform/images.json"
stage=${HELIODOR_ORFS_DIR:-$here/$platform/out}/$target
res=$stage/work/results/$platform/heliodor_$target/base
[ -f "$res/6_final.gds" ] || { echo "no finished run in $res" >&2; exit 2; }
tile=$(python3 -c "import json; print(json.load(open('$conf'))['tile_um'])")

cp -p "$here/floorplan.tcl" "$here/gds_image.py" "$conf" "$stage/"
docker run --rm -u "$(id -u):$(id -g)" -v "$stage:$stage" -e HOME="$stage" \
    -w /OpenROAD-flow-scripts/flow "$image" bash -c "
        set -e
        source ../env.sh > /dev/null 2>&1
        FLOORPLAN_ODB=$res/6_final.odb FLOORPLAN_TILE=$tile FLOORPLAN_OUT=$stage/floorplan.txt \
            openroad -no_init -exit $stage/floorplan.tcl
        # The lowest D-cache macro, and the tile with the most cell area.
        at=\$(awk '\$1 == \"die\" { u = \$6; t = \$7 }
            \$1 == \"macro\" && \$2 ~ /u_dc/ && (my == \"\" || \$4 < my) { mx = \$3; my = \$4 }
            \$1 == \"cells\" { a[\$2 \" \" \$3] += \$5 }
            END { for (k in a) if (a[k] > best) { best = a[k]; split(k, c) }
                  print mx / u, my / u, (c[1] + 0.5) * t / u, (c[2] + 0.5) * t / u }' $stage/floorplan.txt)
        python3 $stage/gds_image.py $res/6_final.gds $stage/images.json $stage \$at"
python3 "$here/floorplan.py" "$stage/floorplan.txt" "$root/book/src/img" "$conf"
python3 "$here/layout.py" "$stage" "$conf"
python3 - "$conf" "$stage" "$root/book/src/img" << 'EOF'
import json, shutil, sys
conf = json.load(open(sys.argv[1]))
for fig in conf["figures"]:
    shutil.copy(f"{sys.argv[2]}/{fig}{conf['suffix']}.png", sys.argv[3])
EOF
