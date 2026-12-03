# SPEC CPU2006 on heliodor (SimPoint)

These scripts measure SPEC CPU2006 v1.2 on the RTL with SimPoint intervals: the
ref workloads run once under QEMU user mode to profile them and to take
checkpoints of the chosen intervals, spike checks every checkpoint, and the
Veryl simulator runs each checkpoint on the SoC. A whole ref run is out of reach
at simulator speed (about 20k cycles per second), so the intervals stand in for
it.

Results are SimPoint-based estimates. They do not follow the SPEC run rules and
must be labeled as estimates wherever they are published.

## What stays on this machine

SPEC CPU2006 is licensed. Its sources, inputs and binaries are never
committed, and nothing built from them leaves the machine: the installed suite
(`test/spec/cpu2006/`), the profiles, the checkpoints and the loader ELFs
(everything under `test/spec/out/`) and the generated tests
(`tb/test_spec_gen.veryl`) are gitignored. Only the configs and scripts in this
directory are tracked.

## Prerequisites

- The SPEC CPU2006 v1.2 suite, installed into `test/spec/cpu2006/` of the main
  checkout (`install.sh -d <dir>` from the suite media). `SPEC_HOME` points
  elsewhere.
- The cross toolchains: `toolchain/fetch.sh linux elf` (the Linux GCC builds the
  benchmarks, the ELF GCC the checkpoint loader).
- QEMU user mode with plugins: `toolchain/fetch.sh qemu`.
- SimPoint 3.2: `toolchain/fetch.sh simpoint`.
- spike: `toolchain/fetch.sh spike`.
- The QEMU plugins: `make -C test/spec/ckpt` (`libckpt.so`, `libguest.so`).

## Guest conditions

`qemu-run.sh` runs every workload with an empty environment, `-cpu rv64`, a
256 GiB address space (`-R 0x4000000000`, the user half of Sv39), `-seed 1` and
`libguest.so`, which hides the host (`/proc/self/exe`, the block size, the
clock) and makes `riscv_hwprobe` fail so that glibc picks the routines it picks
on the target's Linux. With these a workload retires the same instruction
stream on every run. Changing any of them changes the instruction counts, and
everything from the profiles on has to be redone.

A checkpoint is reproduced only by running the workload through runspec as
`ckpt.sh` does: started any other way, the workload sees different open file
descriptors and a different stack, and its instruction stream shifts.

## Rebuilding the data

All outputs go to `test/spec/out/` of the main checkout (`P` below). The QEMU
steps run eight runspec instances at a time (`LANES`).

```bash
P=test/spec/out
test/spec/spec.sh --action=build all                    # cross-build the 29 benchmarks
test/spec/spec.sh --action=validate --size=test all     # optional: check the build under QEMU

test/spec/profile.sh $P/bbv_ref                         # ref runs with basic-block vectors
test/spec/simpoints.sh $P/bbv_ref                       # the full set: SimPoint, maxK 30

WARMUP=10000000 LEN=10000000 test/spec/ckpt.sh $P/bbv_ref $P/ckpt_full
```

`profile.sh` also validates the outputs of the runs. The intervals are 10
million instructions. `simpoints.sh` writes `<n>.simpoints`, `<n>.weights` and
`<n>.intervals` (the workload's length in intervals) next to the vectors of
each workload `n` of a benchmark. `ckpt.sh` reruns the workloads and opens a
checkpoint `WARMUP` instructions before each chosen interval; it holds the
warmup and the first `LEN` instructions of the interval.

### The quick set

Comparisons before and after a change use a fixed set of two points per
workload, 110 checkpoints, with a warmup and a measured part of one million
instructions each:

```bash
mkdir -p $P/bbv_k2
for f in $P/bbv_ref/*/*.0.bb; do
  b=$(basename $(dirname $f)); mkdir -p $P/bbv_k2/$b; ln -s $f $P/bbv_k2/$b/
done
MAXK=2 test/spec/simpoints.sh $P/bbv_k2
python3 test/spec/pick.py --top 9 $P/bbv_k2 $P/lite_pts
WARMUP=1000000 LEN=1000000 test/spec/ckpt.sh $P/lite_pts $P/ckpt_lite
```

### Checking the checkpoints on spike

```bash
test/spec/ckpt/replay.sh $P/ckpt_lite/429.mcf/0/<interval> $TMPDIR/replay
```

`replay.sh` builds a machine-mode loader around the checkpoint, runs it on
spike for the checkpoint's instruction count (an icount trigger counts the
user-mode instructions) and compares every register with the end of the
checkpoint. It exits 0 when they match. Every checkpoint of the quick set and
of the full set matches, except `416.gamess/2/119232` of the full set: QEMU
counted four instructions fewer than it ran in that window, and spike matches
with four more. The window's contents are right and the RTL runs count the
instructions themselves, so it is measured as it is.

## Running on the RTL

```bash
python3 test/spec/gen_rtl.py --len 1000000 $P/ckpt_lite     # the quick set
python3 test/spec/gen_rtl.py $P/ckpt_full                   # the full set
VERYL_AOT_C_ASYNC=0 VERYL_BACKEND_DIAG=1 taskset -c 0-3 \
  veryl test --ignored --test test_spec_ --format json > $P/run.json
```

`gen_rtl.py` builds a loader ELF next to each checkpoint and writes one
`#[test]` module per checkpoint into `tb/test_spec_gen.veryl`. The harness
(`tb/spec_soc_harness.veryl`) counts the user-mode retirements, measures the
cycles of the `--len` instructions after the warmup and fixes the outcome at
the end of that part (the process runs on into pages the checkpoint does not
hold). `veryl test` runs as many tests at once as the CPUs it may use, so
`taskset` caps it. Run it outside the sandbox and check that the report has
`fell_back: 0`. The quick set takes about an hour on four cores; the full set,
1,061 checkpoints of ten million instructions, about a hundred hours.

## Reports

```bash
python3 test/spec/report.py $P/lite_pts $P/run.json
python3 test/spec/report.py --base $P/old.json $P/lite_pts $P/new.json
```

A workload's CPI is the weighted CPI of its points, and a benchmark's that of
its workloads weighted by their lengths. The geomeans are taken over CINT, CFP
and all 29 benchmarks. With `--base`, the report prints each benchmark's IPC
change against the base run. The points dir is the one the checkpoints came
from (`$P/lite_pts` for the quick set, `$P/bbv_ref` for the full set).

## Layout of `test/spec/out/`

| Path | Contents |
|---|---|
| `bbv_ref/<benchmark>/` | Basic-block vectors of the ref workloads and the full set of points |
| `bbv_k2/`, `lite_pts/` | The maxK 2 points and the quick set picked from them |
| `ckpt_full/`, `ckpt_lite/` | Checkpoints: `<benchmark>/<n>/<interval>/` with `start.regs`, `end.regs`, `pages.bin`, `sys.txt`, `sysmem.bin` |
| `*.json` | `veryl test` reports of RTL runs |
