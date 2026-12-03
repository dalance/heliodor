# Performance

This chapter gives cycle counts, not times: they do not depend on the clock
frequency, which is a property of the synthesis flow and the target. All figures
are from the Veryl simulator with the memory model of the test harness (a fixed
latency AXI4 slave), so DRAM latency is whatever that model provides. Real systems
differ, mostly in how long a cache miss takes.

## Benchmarks

Four bare-metal programs run from the test harness to completion. The harness
freezes the cycle count and the retired-instruction count when the program writes
`tohost`; IPC is instructions retired divided by cycles. No interrupts occur.

| Benchmark | Configuration | Cycles | Instructions | IPC |
|---|---|---|---|---|
| Dhrystone | 2-wide | 183,118 | 264,835 | 1.446 |
| Dhrystone | 4-wide | 157,330 | 264,835 | 1.683 |
| CoreMark | 2-wide | 240,835 | 343,861 | 1.428 |
| CoreMark | 4-wide | 183,334 | 343,861 | 1.876 |
| FP matrix multiply (`fpmm`) | 2-wide | 950,141 | 1,517,201 | 1.597 |
| FP matrix multiply (`fpmm`) | 4-wide | 755,149 | 1,517,201 | 2.009 |
| Sparse matrix-vector product (`spmv`) | 2-wide | 33,130 | 37,656 | 1.137 |
| Sparse matrix-vector product (`spmv`) | 4-wide | 24,589 | 37,656 | 1.531 |

CoreMark is the upstream EEMBC source, vendored under `test/c/coremark/`, built
with `-O2 -march=rv64imafdc` and run for one iteration. The harness times the whole
program, one-time setup included, so the steady state comes from a second image
that runs 10 iterations (`coremark10`): the difference of the two runs is the cost
of 9 iterations. Per iteration the 2-wide core takes 208,036 cycles for 329,214
instructions (IPC 1.58) and the 4-wide core 153,617 cycles (IPC 2.14). The
frequency-independent figure is 10^6 divided by the cycles of one iteration:
CoreMark/MHz is **4.81** for the 2-wide core and **6.51** for the 4-wide core.
These are not official scores.

A second build, `coremark_o3` (and `coremark_o3_10`), uses `-O3
-march=rv64gc_zba_zbb_zbs`, closer to the conditions of published scores. Per
iteration it retires 304,628 instructions in 193,845 cycles on the 2-wide core (IPC
1.57, CoreMark/MHz 5.16) and in 147,431 cycles on the 4-wide core (IPC 2.07,
CoreMark/MHz 6.78). `test/gates/perf_report.py` computes the steady state and the
cycle breakdown from the test output.

`spmv` has few instructions and misses the cache on almost every load, so its IPC
mostly shows the memory latency.

The instruction counts are exact and equal in both configurations. The cycle counts
are exact too, and they are reproducible: a rerun gives the same numbers.

### Run them

The benchmarks are `#[ignore]` tests, so pass `--ignored`. The 1-iteration runs
take a minute or less each, the 10-iteration CoreMark runs up to about ten minutes:

```bash
veryl test --ignored --test test_cbench_              # the 2-wide and 4-wide benchmarks
veryl test --ignored --test test_cbench_w2_coremark   # one benchmark
```

Each test prints a line `arch: tohost=00000001 cycles=<n> instret=<n> ...` and
`<core> bench <name>: tohost=00000001 pass=1`. The hex images are committed under
`test/hex/`. To rebuild them, source the cross toolchain and run
`make -C test/c/dhrystone`, `make -C test/c/bench` and `make -C test/c/coremark`.
The first two use the benchmark sources of the riscv-tests clone in
`test/riscv-arch-test/upstream` (see
[Getting started](getting-started.md#rebuild-test-programs)); CoreMark is vendored,
and its makefile builds all four images. A CoreMark image rebuilt with a different compiler can differ from the committed
one, and then its cycle count differs too.

## SPEC CPU2006

SPEC CPU2006 v1.2 runs on the RTL through SimPoint intervals: the ref workloads
are profiled once under QEMU user mode, SimPoint 3.2 picks the representative
intervals of ten million instructions, and a checkpoint of each interval (its
pages, registers and syscall results) runs on the SoC after a warmup. A
benchmark's CPI is the weighted CPI of its intervals. These figures are
estimates, not results under the SPEC run rules. SPEC itself is licensed, so the
repository holds only the scripts in `test/spec/`; `test/spec/README.md` covers
installing the suite and rebuilding the profiles and checkpoints.

The full set has 1,061 checkpoints and takes about a hundred hours on four
cores. For comparing a change, a quick set of two points per workload (110
checkpoints, one million instructions of warmup and of measurement each) runs in
about an hour, and the report prints each benchmark's IPC change against an
earlier run:

```bash
python3 test/spec/gen_rtl.py --len 1000000 test/spec/out/ckpt_lite
veryl test --ignored --test test_spec_ --format json > new.json
python3 test/spec/report.py --base old.json test/spec/out/lite_pts new.json
```

### Quick-set figures

These are from the quick set, not the full set of SimPoint points, so they are a
rough excerpt: a SimPoint-based estimate with two intervals per workload and one
million measured instructions after one million of warmup. The core is the
2-wide configuration with the default 512 KiB L2, and memory is the harness's
fixed-latency model. The geomean of IPC is 0.959 over the 12 integer
benchmarks, 1.100 over the 17 floating-point benchmarks and 1.039 over all 29.

| Benchmark | IPC | Benchmark | IPC |
|---|---|---|---|
| 400.perlbench | 1.086 | 453.povray | 0.943 |
| 401.bzip2 | 1.246 | 454.calculix | 1.599 |
| 403.gcc | 0.943 | 456.hmmer | 1.318 |
| 410.bwaves | 0.773 | 458.sjeng | 1.126 |
| 416.gamess | 1.311 | 459.GemsFDTD | 1.506 |
| 429.mcf | 0.334 | 462.libquantum | 1.652 |
| 433.milc | 1.230 | 464.h264ref | 1.439 |
| 434.zeusmp | 0.655 | 465.tonto | 1.075 |
| 435.gromacs | 0.866 | 470.lbm | 0.858 |
| 436.cactusADM | 0.831 | 471.omnetpp | 0.607 |
| 437.leslie3d | 1.112 | 473.astar | 0.838 |
| 444.namd | 1.305 | 481.wrf | 0.952 |
| 445.gobmk | 0.982 | 482.sphinx3 | 1.785 |
| 447.dealII | 1.583 | 483.xalancbmk | 0.803 |
| 450.soplex | 1.048 |  | |

## Linux boots and litmus

Cycles to the SBI shutdown (`x3 == 0xAA`) of the boots in
[Running Linux](running-linux.md), and of the four-hart litmus run. Counts of the
boots are reproducible to the cycle for a given source tree, but they move by tens
of thousands of cycles whenever the memory system or the firmware changes by a few
cycles: the time in a boot comes from `mtime`, and a different arrival time of one
timer interrupt shifts the kernel's wait loops by whole timer ticks (400,000 cycles
at the default time base).

| Test | Harts | 2-wide | 4-wide |
|---|---|---|---|
| Linux 5.15 | 1 | 14,695,563 | 12,339,450 |
| Linux 5.15 | 2 | 19,446,659 | 16,876,581 |
| Linux 5.15 | 4 | 25,485,977 | 22,692,494 |
| Linux 6.6 | 1 | 21,497,361 | 18,493,860 |
| Linux 6.6 | 2 | 47,434,921 | 61,570,636 |
| Linux 7.1 | 1 | 19,436,507 | 16,881,517 |
| Linux 7.1 | 2 | 31,242,059 | 36,973,532 |
| Linux 7.1 with vector | 1 | 20,946,860 | 17,991,524 |
| Guest Linux under the hypervisor | 1 | 18,792,075 | 16,328,753 |
| RVWMO litmus battery | 4 | 5,122,506 | 5,201,592 |

The 4-wide core is faster on the single-hart boots. On the 6.6 and 7.1 two-hart
boots it takes more cycles than the 2-wide core. A boot is a poor measure of
throughput, because kernel waits tied to `mtime` and the timing of the other hart
move the count; the benchmarks above are the measure.

### Simulation speed

The Veryl simulator with the default `cc` backend runs the 2-wide core at roughly
35,000 cycles per second on one hart and 2,700 on four harts, so the one-hart 5.15
boot takes about 7 minutes and the four-hart boot about three hours. The 4-wide
core is slower, about 1,300 cycles per second at four harts. Speeds depend on the
machine.

## Area

[Synthesis](soc-integration.md#synthesis) has the logic size of the SoC and the
core on a Xilinx UltraScale+ part.
