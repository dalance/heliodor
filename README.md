# Heliodor

**Heliodor** is a from-scratch, out-of-order RV64 RISC-V application-processor core
written in [Veryl](https://veryl-lang.org/). It implements every mandatory
extension of the **RVA23** profile (RVA23U64 and RVA23S64; RVA23.1 adds no
mandatory ones): RV64GCB, the vector (V) extension and the hypervisor (H)
extension, in machine, supervisor and user modes.
It boots unmodified mainline Linux 7.1 on 1, 2 and 4 harts through OpenSBI to
an SBI shutdown, and boots a guest Linux under a bare-metal type-1 hypervisor.

## Documentation

The documentation is **The Heliodor Book**, in
[English](https://dalance.github.io/heliodor/) and
[Japanese](https://dalance.github.io/heliodor/ja/). Its sources are in `book/src/`;
to build it locally, run `toolchain/fetch.sh book` and `book/build.sh`, and open
`book/out/en/index.html` or `book/out/ja/index.html`.

| Chapter | Content |
|---|---|
| Introduction | Features, the supported ISA, limits |
| Getting started | Install the tools, build, run the tests, run on Verilator |
| Architecture | Pipeline, module map, directory layout |
| Configuration | The 2-wide and 4-wide configurations and what each value controls |
| SoC integration | Ports, AXI4 memory interface, memory map, interrupts, the I/O path, DMA engine and IOMMU, power management, debug, firmware requirements |
| Synthesis | FPGA synthesis with Vivado, the ASIC flow on IHP SG13G2 |
| Running Linux | Boot images, boots on the Veryl simulator and Verilator, the hypervisor guest |
| Verification | Long tests, riscv-tests, ACT4, litmus, spike co-simulation, random programs |
| Performance | Benchmark and boot cycle counts |
| Contributing | Workflow and conventions |

## Status

A parameterized, PRF-based out-of-order core in two supported configurations:
**W2** (2-wide, the default) and **W4** (4-wide). It has non-blocking write-back L1
caches kept coherent through a MESI-directory L2, an AXI4 memory port, Sv39 virtual
memory, a decoupled in-order vector unit (VLEN = 128), the two-stage MMU of the
hypervisor extension, a RISC-V Debug Module and a coherent 1, 2 or 4-hart SoC
(8 harts is a declared configuration, not yet verified) with the AIA interrupt
controllers, an I/O-coherent AXI4 slave port for DMA, a DMA engine and a RISC-V
IOMMU. WFI stops the hart's clock, idle FP and vector units stop theirs, and
a hart can be powered down and woken by an interrupt, which Linux uses for CPU
hotplug and cpuidle through an OpenSBI driver. The design synthesizes
with Vivado (`synth/vivado/`), and one core goes through to GDS on IHP SG13G2 with
OpenROAD (`synth/orfs/`).

It passes the official riscv-tests suites and 3,790 of the 3,800 tests of the
pinned ACT4 RVA23 suite (W2 and W4), and its retire stream is compared with
spike and the Sail model. The Linux boots, a guest boot, and the RVWMO litmus tests
pass.

| Benchmark | W2 | W4 |
|---|---|---|
| CoreMark (1 iteration) | 240,837 cycles, IPC 1.428 | 183,253 cycles, IPC 1.876 |
| Dhrystone | 183,619 cycles, IPC 1.442 | 157,832 cycles, IPC 1.678 |

## Quick start

Heliodor needs Veryl 0.23.0 or newer ([install](https://veryl-lang.org/install/)),
and spike for the co-simulation component that `Veryl.toml` declares:

```bash
toolchain/fetch.sh spike
veryl build
veryl test --test test_w2_rv64ui_add       # four tests, about 30 seconds
```

The book's Contributing chapter describes the development workflow and which tests
to run for a change.

## Repository layout

```
src/        the core (src/core), caches (src/cache), MMU (src/mmu), peripherals (src/peripheral)
            and shared packages (src/pkg)
tb/         Veryl testbenches and harnesses
sim/        Verilator wrappers
cosim/      the spike co-simulation component
synth/      Vivado synthesis scripts
test/       test programs and runners: riscv-tests, ACT4, Linux images, hypervisor,
            litmus, random programs
toolchain/  pinned cross toolchains and tools (fetched, not committed)
book/       the user book
doc/        design records (in Japanese)
```

## References

- **[ReOVE]** Masayuki Kimura and Ryota Shioya, "ReOVE: Restricted Out-of-Order
  Execution for Superscalar Processors with Vector Extension," in *Proc. ACM/IEEE
  International Symposium on Low Power Electronics and Design (ISLPED '24)*,
  Newport Beach, CA, USA, 2024.
  DOI: [10.1145/3665314.3670805](https://doi.org/10.1145/3665314.3670805). The
  decoupled, in-order vector unit follows this scheme.
