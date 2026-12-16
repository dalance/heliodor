# Verification

Heliodor is checked in layers, from unit tests that take seconds to Linux boots
and compliance suites that take hours. This chapter lists the layers, how to run each one, and what a pass means. The
cycle counts and timings quoted here are for the 2-wide configuration unless a
column says otherwise; [Performance](performance.md) has the full set.

| Layer | What it checks | Where |
|---|---|---|
| [Default test run](#the-default-test-run) | Unit tests, directed tests, the riscv-tests suites, short litmus tests | `veryl test` |
| [Compliance suites](#compliance-suites) | The official riscv-tests and ACT4 (RVA23) suites | `test/riscv-arch-test/`, `test/act/` |
| [Memory-model tests](#memory-model-tests) | RVWMO litmus tests, on four harts and from the official suite | `test/litmus/`, `test/glt/` |
| [Linux and hypervisor boots](#linux-and-hypervisor-boots) | Mainline Linux on 1, 2 and 4 harts, a guest Linux under the hypervisor | `test/linux/`, `test/hv/` |
| [Co-simulation with spike](#co-simulation-with-spike) | Every retired instruction against the spike simulator | `cosim/spike/`, `test/gates/run_gc.py` |
| [Random programs](#random-programs) | Generated instruction streams under the same co-simulation | `test/gr/` |
| [Debug tests](#debug-tests) | The Debug Module, with OpenOCD and GDB | `test/debug/` |
| [Verilator cross-check](#verilator-cross-check) | The same boots on a second simulator | `sim/verilator/` |

## What every test checks

The testbench harnesses watch the core only through its observation ports (see
[Architecture](architecture.md#observation-ports)). A test passes when

- the program reports success: `tohost` is 1 for a bare-metal test, a Linux
  boot through OpenSBI writes 1 to its test register at the SBI shutdown, and
  the guest boot under the hypervisor leaves `x3` at `0xAA`;
- every invariant-checker flag (`o_chk`, from the `chk_*` modules) is zero and the
  AXI error flags are zero;
- where the test runs in lockstep or under co-simulation, every retire record
  agrees with the reference.

The checkers and the retire records exist only when `HELIODOR_CHK` and
`HELIODOR_OBS` are defined; `veryl test` defines both. Every instruction that
retires is described by one retire record: program counter, instruction, register
and memory effects, and trap information. The reference models consume that stream.

## The default test run {#the-default-test-run}

`veryl test` runs every `#[test]` module that is not `#[ignore]`. It covers:

- unit tests of the blocks: the front end, the load/store unit, the caches, the
  TLB and the page-table walker, the PMA table, the configuration constraints;
- directed assembly programs for the privileged architecture, the hypervisor, the
  vector unit, PMP, atomics, interrupts and the debug flow (a scripted Debug Module
  test that drives the APB port);
- the cache-block tests, which check the DRAM contents behind the AXI port after
  `cbo.clean`, `cbo.flush` and `cbo.inval`;
- the multi-hart coherence tests and a short two-hart litmus run;
- the I/O path: the I/O slave port against harts that write the same lines,
  every DMA engine operation, the coherence of DMA with two and four harts, and
  the IOMMU's translation modes, caches, queues, faults and performance counters;
- the riscv-tests suites, on both configurations (`test_w2_*` and `test_w4_*`).

Most 2-wide arch tests also run in lockstep against golden traces: recorded
retire streams that a change must reproduce, so they catch any change in what
the core retires. A test fails at the first record that differs.

A full run is about 930 tests and takes well under an hour on a quiet machine. It
needs no cross toolchain, because the hex images are committed, but it does need
the spike component to be buildable (see [Getting started](getting-started.md)).

## Long tests {#long-tests}

These tests are marked `#[ignore]`, so `veryl test` skips them. Run each one with
`veryl test --ignored --test <name>`. Their names give the core (`w2` or `w4`),
the target and the number of harts. [Contributing](contributing.md#which-tests-to-run)
says which of them to run for which change.

| Test | Expected | What it catches |
|---|---|---|
| `test_w2_litmus_n4` | pass, 4,393,918 cycles | Memory-model errors, under four-way barrier and bus stress. A hit on a forbidden outcome is a memory-model bug. |
| `test_w2_linux_n1` | pass, 26,586,926 cycles | Errors in a real operating-system boot on one hart, through OpenSBI on the AIA interrupt controllers: the APLIC and the IMSIC files and their CSRs, what OpenSBI uses (PMP with Smepmp, the PMU counters, Zkr), the vector unit under the kernel, RERI error reporting, and a power-down from cpuidle |
| `test_cosim_w2_linux_n1` | pass, the same cycles, no difference | Any difference in the retired instructions of the whole boot, against spike |
| `test_w2_linux_n2` | pass, 34,234,647 cycles | Errors that appear only with more than one hart: inter-processor MSIs, HSM stop and start with a power-down, wake-up by MSI |
| `test_cosim_w2_linux_n2` | pass, the same cycles, no difference | The same comparison with spike on two harts |
| `test_w2_linux_n4` | pass, 40,451,015 cycles | Livelocks and races that no smaller test shows |
| `test_w2_hvlinux_n1` | pass, 15,180,247 cycles | Errors in the two-stage (hypervisor) MMU under load, and in a guest interrupt file, with the guest Linux taking its interrupts from it |
| `test_w2_linux_axi_n1` | pass, 27,989,561 cycles | The one-hart boot with the AXI4 memory model reordering responses between IDs and stalling every ready signal now and then |
| `test_w2_linux_io_n1` | pass, 31,435,217 cycles | Errors in the IOMMU and the DMA engine under Linux: the `riscv-iommu` driver translates the DMA of `dmatest` |
| `test_w2_linux_io_n2` | pass, 32,708,941 cycles | The same on two harts |
| `test_w2_litmus_ioload_n4` | pass, 4,472,645 cycles | The four-hart litmus battery with random DMA on the I/O slave port: errors in the I/O path's coherence, and DMA that starves the harts |
| `test_w2_linux_ioload_n4` | pass, 40,938,739 cycles | The four-hart boot with the same DMA load |

All of them build the SoC's default I/O path; only the `io` boots and the
`ioload` tests put traffic on it. `test_w2_hvlinux_n1` runs
the committed `test/hv/hv_dram.hex`; see [Running Linux](running-linux.md#guest-linux-under-a-hypervisor).
The 4-wide counterparts replace `w2` by `w4`: `test_w4_litmus_n4`,
`test_w4_linux_n1`, `test_w4_linux_n2`, `test_w4_linux_n4`,
`test_cosim_w4_linux_n1`, `test_cosim_w4_linux_n2`, `test_w4_hvlinux_n1`,
`test_w4_linux_io_n1` and `test_w4_linux_io_n2`.

The `ioload` tests drive the I/O slave port with `tb/io_load_master.veryl`.
After filling a 64 KiB write region that the software never touches (above the
litmus program in its 4 MiB of DRAM; in the upper half of a 64 MiB DRAM, above
the memory node of the device tree, for the boot), it keeps up to four reads and
four writes in flight, each channel issuing on half of the cycles: random INCR
and WRAP bursts of 1 to 16 beats with random IDs. A read goes to the write
region, to a small window of the data the harts share (the litmus variables, or
the kernel's data), or anywhere in their memory; a write goes to the write region
only, with random data and strobes. The master checks every response and every
read of the write region against a shadow copy, and reads the whole region back
once hart 0 is done. The test passes only if the hart side passes and the master
sees no mismatch.

Boot and litmus cycle counts drift with every performance change. A result is
equal to a previous one only to within the 10,000-cycle step of the test's counter;
the harness's `boot:` line has the exact value.

## Compliance suites {#compliance-suites}

### riscv-tests

The official `riscv-software-src/riscv-tests` ISA suites are built into hex images
under `test/riscv-arch-test/build/<suite>/`: `rv64ui`, `rv64um`, `rv64ua`,
`rv64uc`, `rv64uf`, `rv64ud`, the privileged `rv64mi` and `rv64si`, the B
extension suites (`rv64uzba`, `rv64uzbb`, `rv64uzbs`), the Zbkb and Zbkx suites
(`rv64uzbkb`, `rv64uzbkx`), the cache-block suite
(`rv64mzicbo`), and the user suite run under Sv39 with demand paging. Vector
programs have their own directed suites. The `#[test]` modules are generated by
`test/gates/gen_core_tests.py` from the lists `test/gates/*.list`: edit the lists
and rerun the generator, not the generated files.

```bash
veryl test --test test_w2_rv64ui            # all rv64ui tests on the 2-wide core
```

A test loads its hex into a 1 MiB DRAM at `0x8000_0000`, boots at that address, and
passes when `tohost` is 1; a value above 1 is the number of the failing subtest.

To rebuild the images you need the riscv-tests sources, which the repository does
not contain:

```bash
git clone https://github.com/riscv-software-src/riscv-tests.git test/riscv-arch-test/upstream
(cd test/riscv-arch-test/upstream && git submodule update --init env)
source toolchain/env.sh
make -C test/riscv-arch-test all
```

A rebuilt image differs from the committed one when your compiler version differs
from the one that built it. The lockstep tests compare against golden traces of the
committed images, so rebuild only what you intend to change.

### ACT4 (RVA23)

ACT4 is the RISC-V Architectural Compliance Test framework (`riscv/riscv-arch-test`).
Its tests cover the RVA23 profile, including the vector, hypervisor, PMP,
state-enable and counter extensions. Their expected results come from Sail, the
formal model of the RISC-V specification, so they check Heliodor against the
specification itself. The spike co-simulation, by contrast, compares Heliodor
with another implementation, and the golden trace with its own recorded behavior.
Heliodor pins the framework to an exact commit and Sail to 0.16
(`toolchain/versions.env`, `test/act/Makefile`). `test/act/README.md` has the
details of the configuration.

```bash
toolchain/fetch.sh all && source toolchain/env.sh
make -C test/act                                  # generate the images (needs Ruby 3.4+, uv, Sail)
python3 test/gates/run_act.py --core w2                   # run all suites on the 2-wide core
python3 test/gates/run_act.py --core w4 --pass-fail --suite i,zba    # a subset, pass/fail only
```

`run_act.py` writes temporary test modules,
runs them, and judges each result. A test passes when `tohost` is 1 and the
checkers are clean; where a golden trace exists, its final hash must also match.

Result on the pinned suite, 3,800 tests:

| Configuration | Passing | Tests that fail |
|---|---|---|
| 2-wide | 3,790 | seven tests the Sail 0.16 reference cannot judge: one hypervisor test that needs Sscsrind, three hypervisor tests that read `hvictl`, `stopi` or `vstopi` from VU-mode (a virtual-instruction exception with the AIA, illegal without it) and three state-enable tests that set the AIA and IMSIC bits of `mstateen0` and `hstateen0`; two Zkt timing tests whose two timed runs differ by one front-end cycle; and one test that writes `mtime` |
| 4-wide | 3,790 | the same seven, the `mtime` test, and two tests that expect a trigger count of 2 (the 4-wide core has 4) |

Each of these has a known cause and none points at the architecture of the core.
Two Sdtrig tests do not fit the 4 MiB harness memory and are excluded with a note
in the list.

## Memory-model tests {#memory-model-tests}

`test/litmus/litmus.S` is a hand-written RVWMO litmus program: message passing
with fences, address dependencies and acquire/release, store buffering, coherence
(CoRR and CoWW), load buffering with a data dependency, an atomic-counter test,
an LR/SC lock test, and IRIW on four harts. Each test runs thousands of iterations
framed by a barrier, with random jitter so that the harts overlap at varying
offsets. The program writes a histogram and `tohost`: 1 means no forbidden outcome
was seen. A short two-hart battery is part of `veryl test`
(`test_w2_litmus_n2`); the four-hart one is a [long test](#long-tests).

`test/glt/run_glt.py` runs the official RISC-V litmus tests
(`litmus-tests-riscv`) against the herd7 model with `riscv.cat`. It converts the
tests that need up to four threads into programs, runs them, and fails if a final
state occurs that herd7 forbids. About 4,000 tests apply; the families that need
load-acquire and store-release instructions (Zalasr) are not run because the core
does not implement that extension.

```bash
toolchain/fetch.sh glt                                  # litmus tests + herd7 (builds OCaml; needs sockets)
python3 test/glt/run_glt.py herd                                # herd7 on every test
python3 test/glt/run_glt.py run --core w2 --harts 2             # the default set on two harts
```

## Linux and hypervisor boots {#linux-and-hypervisor-boots}

The boots are the largest tests: unmodified Linux 7.3 through OpenSBI on one,
two and four harts, on the AIA interrupt controllers, with a kernel built with
vector support whose `/init` runs a vector self-test; a kernel with the
drivers of the DMA engine and the IOMMU, running `dmatest` through the IOMMU; and a guest Linux under the bundled hypervisor, taking its interrupts
from a guest interrupt file. They are described in
[Running Linux](running-linux.md). A boot runs thousands of instructions through
every part of the system, so it finds the bugs that the directed tests do not.

## Co-simulation with spike {#co-simulation-with-spike}

The core's retire records are compared, one record at a time and field by field,
with the spike instruction-set simulator. This is online: a Veryl component
(`cosim/spike`) steps a spike hart for each retired instruction, makes spike take
each interrupt the core takes, and reports the first difference. With several
harts it runs one spike hart per core over a shared memory and feeds the values of
reads that may observe another hart from the core, since the retire order is not
the coherence order. The one-hart and two-hart Linux boots run under
co-simulation as well (`test_cosim_w2_linux_n1` and `test_cosim_w2_linux_n2`),
from the first instruction of the boot ROM to the shutdown. When a hart powers
down (`o_pwr_off` rises), the component resets its spike hart; until the core
writes an integer register again, a read of it takes the core's value, since
the value before the power-down is lost.

spike is not fetched by default. `toolchain/fetch.sh spike` builds the pinned
version, and `veryl build` and `veryl test` need it because `Veryl.toml` declares
the component (set `SPIKE_HOME` to use a spike build elsewhere).

```bash
toolchain/fetch.sh spike
python3 test/gates/run_gc.py --core w2                         # the riscv-tests and directed lists
python3 test/gates/run_act.py --core w2 --cosim                # every ACT4 test
veryl test --ignored --test test_cosim_w2_rv64ui_add        # one cosim testbench
veryl test --ignored --test test_cosim_w2_linux_n1          # the one-hart Linux boot
```

The `tb/rvfi_adapter.veryl` module presents the same records as RISC-V Formal
Interface (RVFI) signals, for tools that read RVFI.

## Random programs {#random-programs}

`test/gr/run_gr.py` generates random instruction streams, assembles them and runs
each one under the spike co-simulation. The generator covers scalar integer and
floating-point instructions, privileged code (traps, interrupts, paging, PMP),
vector code, and hypervisor code, alone and in combination, and it reports the
mnemonics no program reached. A program passes when the core writes `tohost` 1 and
the co-simulation sees no difference.

```bash
python3 test/gr/run_gr.py --core w2 --seeds 1-50               # scalar programs
python3 test/gr/run_gr.py --core w2 --priv --seeds 1-50        # privileged
python3 test/gr/run_gr.py --core w2 --vec --seeds 1-50         # vector
python3 test/gr/run_gr.py --core w2 --hyp --seeds 1-50         # hypervisor
python3 test/gr/run_gr.py --fixed test/gr/fixed.list           # the recorded sets, with their record counts
```

The generator is deterministic: a seed gives the same program, so a failure
reproduces with its seed.

## Debug tests {#debug-tests}

The Debug Module is tested in two ways. Scripted tests in `veryl test` drive the
APB port directly and check halt, resume, step, abstract commands, the program
buffer, System Bus Access, triggers, groups and reset. On Verilator, the
riscv-tests debug suite (`gdbserver.py`) runs against the SoC through OpenOCD and
GDB, with a testbench JTAG transport; `test/debug/run_gg.sh` runs it and
`test/debug/` holds the OpenOCD configurations and the list of tests that are
excluded with a reason. See [SoC integration](soc-integration.md#debug).

## Verilator cross-check {#verilator-cross-check}

Boots and litmus runs also run on Verilator. The Veryl simulator is much newer
than Verilator, so a mature, independent simulator is a useful check on it. The
two give the same cycle counts, so a difference points at a bug in a simulator
rather than in the design. They are therefore run after a Veryl update or when
a result looks like a simulator bug, not after each change to the design.
Build with `+define+HELIODOR_CHK+HELIODOR_OBS`, as the harnesses need the retire
records. The wrappers are listed in
[Running Linux](running-linux.md#run-a-boot-on-verilator).

## Coverage and firing counters

Two checks measure whether the tests exercise the design.

- **Event wires.** Every mechanism has a registered event wire in `o_perf`
  (each retry reason, each kind of kill, each forwarding hit). `test/gates/fire_check.py`
  checks a matrix of events against the logs of the tests and fails when an event
  that must fire in a given test does not.
- **Coverage.** `test/gates/cov_report.py` reports functional coverage from the
  co-simulation records (instructions by mode, traps by cause, CSR accesses,
  vector types, memory accesses), measured against the set of implemented cases
  so that a hole is a case no test reached. `sim/verilator/run_cov.py` reports
  line and toggle coverage of the RTL on Verilator.
