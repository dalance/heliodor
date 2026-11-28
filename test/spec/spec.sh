#!/usr/bin/env bash
# Run SPEC CPU2006 runspec with the heliodor config: build the riscv64 binaries
# and run them under QEMU user mode.
#
#   test/spec/spec.sh --action=build all
#   test/spec/spec.sh --action=validate --size=test all
#   SPEC_BBV_DIR=<dir> test/spec/spec.sh ...   # also record basic-block vectors
#
# SPEC_HOME is the installed suite (default test/spec/cpu2006 of the main
# checkout). runspec writes build checksums into its config, so it gets a copy.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
main="$(cd "$(git -C "$root" rev-parse --git-common-dir)/.." && pwd)"
: "${SPEC_HOME:=$main/test/spec/cpu2006}"
: "${TC:=$main/toolchain/linux}"
: "${QEMU:=$root/toolchain/qemu/bin/qemu-riscv64}"
[[ -x "$QEMU" ]] || QEMU="$main/toolchain/qemu/bin/qemu-riscv64"
export QEMU
defs=(--define TC="$TC" --define RUN="$here/qemu-run.sh")

cfg="$SPEC_HOME/config/heliodor-rv64.cfg"
if ! cmp -s <(sed '/^__MD5__/,$d' "$cfg" 2>/dev/null | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}') "$here/heliodor-rv64.cfg"; then
  cp "$here/heliodor-rv64.cfg" "$cfg"
fi
cd "$SPEC_HOME"
# shellcheck disable=SC1091
source ./shrc
exec runspec --config=heliodor-rv64.cfg --tune=base "${defs[@]}" "$@"
