# Running Linux

Heliodor boots unmodified mainline Linux 7.3 to an SBI shutdown through
OpenSBI, and boots a Linux guest under a small type-1 hypervisor. This chapter
explains what a boot consists of and how to run one.

## What a boot is

A boot test loads two images into the SoC testbench:

- A **ROM** hex image in the boot ROM at address 0: a short pre-stage
  (`test/linux/fw/opensbi_prestage.S`) that enables Smrnmi's NMIs, holds the
  RNMI vectors and jumps to OpenSBI with its `fw_dynamic` arguments.
- A **DRAM** hex image at `0x8000_0000`: OpenSBI v1.9 (`fw_dynamic`, generic
  platform) at `0x8000_0000`, the kernel `Image` with its built-in initramfs at
  `0x8020_0000`, and the device tree blob at `0x8060_0000`.

OpenSBI programs the PMP and the CSRs that machine mode owns (see
[Firmware requirements](soc-integration.md#firmware-requirements)), provides
the SBI and starts Linux in supervisor mode. The userspace `/init` of the
initramfs runs its checks and powers the machine off. OpenSBI handles the
system-reset call with the device tree's `syscon-poweroff` node, which writes 1
to a test register just above the memory node, and the boot passes on that
write if no invariant checker has fired. A failed check reboots instead: the
`syscon-reboot` node writes a failure code to the same register, and the test
fails at once.

## Boot images

The images the tests load are committed under `test/hex/`, so you can run the
boots without a Linux toolchain. There are three variants, all on the AIA
platform (the APLIC and the IMSICs; see
[Time and interrupts](soc-integration.md#time-and-interrupts)) with Smrnmi
(see [Errors and RNMI](soc-integration.md#errors-and-rnmi)):

| Variant | Harts | ROM image | DRAM image |
|---|---|---|---|
| `linux` | 1, 2, 4 | `linux_rom.hex` | `linux_n1.hex`, `linux_n2.hex`, `linux_n4.hex` |
| `io`: with the IOMMU and the DMA engine | 1, 2 | `linux_rom.hex` | `linux_io_n1.hex`, `linux_io_n2.hex` |
| `uboot`: through OpenSBI and U-Boot | 1 | `linux_uboot_rom.hex` | `linux_uboot_n1.hex` |

The device trees describe the extensions of the core, and the kernel discovers
them from the device tree. The kernel is built with vector support.

The `linux` device trees declare Smepmp, Zkr and Sscofpmf and have a
`riscv,pmu` node, so OpenSBI locks its own memory with Smepmp, lets supervisor
mode read `seed`, and provides the SBI PMU; the node maps the SBI cycle and
instruction events to the `mhpmevent` selector 8, which counts every cycle, and
selector 9, which counts every retired instruction. The kernel takes its command
line from the device tree and writes to the SBI debug console (`hvc0`). Its
`/init` (`test/linux/init/init.c`) runs a vector self-test in user space across
a system call, takes hart 1 offline and back online through SBI HSM (with more
than one hart), sleeps until a hart has entered the non-retentive idle state
(a [power-down](soc-integration.md#power-management)) through cpuidle, counts cycles, instructions and branch misses with
`perf_event_open`, and injects a corrected and an uncorrected error into the
RERI banks, which the kernel driver `test/linux/drivers/heliodor-reri.c`
(compatible `heliodor,reri`) must report. The tests also check, from the
retired CSR writes, that OpenSBI set `mseccfg.MML` and `mseccfg.SSEED` and that
supervisor mode read an entropy word from `seed`, and print the number of
power-downs. They use `MAP_LINUX`, the PMA table of the AIA platform with the
RERI window and the power controller.

The `io` image adds the [IOMMU](soc-integration.md#iommu) and the
[DMA engine](soc-integration.md#dma-engine). The kernel has the `riscv-iommu`
driver, the engine's dmaengine driver (`test/linux/drivers/heliodor-dma.c`,
compatible `heliodor,dma`) and `dmatest`, with DMA through an IOMMU domain and
strict invalidation. During the boot `dmatest` runs 16 copies on each of the two
channels, and `/init` (`test/linux/init/init_io.c`) powers off only if the IOMMU
probed, the engine is in an IOMMU DMA domain and both channels report no
failure. The device tree puts every hart in an OpenSBI domain without access to
the engine's machine page, so OpenSBI's PMP hides that page from supervisor
mode, and the tests check that PMP entry. They use `MAP_LINUX_IO`, the PMA
table with both devices.

The `uboot` image puts U-Boot between OpenSBI and the `linux` kernel: OpenSBI
starts U-Boot in supervisor mode, and U-Boot runs `booti` on the kernel `Image`
with the device tree it received from OpenSBI. The `/init` checks are those of
`linux`. This boot is not part of the regression.

OpenSBI is built with only the drivers this platform uses
(`test/linux/configs/opensbi_defconfig`), the pre-stage turns off its boot
banner, and `build.sh` applies the patches in
`test/linux/patches/opensbi-*.patch`, which remove repeated walks of the device
tree from OpenSBI's start-up and add the HSM driver of the power controller
(`heliodor,pwr-ctrl`). A hart that is offline or in the non-retentive idle
state is powered down; the kernel stops the idle tick (`NO_HZ_IDLE`), so the
menu governor picks the idle state from the time to the next timer.

The device tree has no `ucb,htif0` node: the HTIF driver of OpenSBI v1.9 keeps
its pointers to custom `tohost` and `fromhost` addresses in non-volatile
variables, so a compiler may drop the final store of its shutdown loop.

## Build an image

`test/linux/build.sh` regenerates the images of one variant with the pinned
Linux toolchain. The kernel release is `KERNEL_TAG` in the script (`v7.3.9`).
You need your own checkout of that kernel source, which the script expects in
`test/linux/src/<tag>/` (git ignores it).

```bash
toolchain/fetch.sh linux
source toolchain/env.sh
git clone --depth 1 --branch v7.3.9 \
    https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git test/linux/src/v7.3.9
test/linux/build.sh linux      # variants: linux | io | guest | uboot
```

To use a checkout elsewhere, set `KERNEL_SRC=/path/to/linux`. Every variant
builds the kernel from the base configuration `configs/kernel_base.config` and a
fragment of its own. The `linux` and `guest` builds apply
`test/linux/patches/linux-reri.patch` for the RERI driver; the `io` build
applies `test/linux/patches/linux-dma.patch`, which adds the engine's driver to
the tree, enables `IOMMU_DMA` for RISC-V and runs `dmatest` late enough to find
the channels. The `linux` and `io` builds clone OpenSBI `v1.9` into
`test/linux/src/opensbi` (or use `OPENSBI_SRC`) and place OpenSBI, the `Image`
and the device trees in the DRAM images. The `uboot` build reuses the `linux`
kernel (run `build.sh linux` first) and clones U-Boot into
`test/linux/src/u-boot` (or uses `UBOOT_SRC`). The `guest` build makes only the
kernel `Image` of the [hypervisor guest](#guest-linux-under-a-hypervisor).

The directory holds the sources of everything that is not the kernel:

| Path | Content |
|---|---|
| `test/linux/fw/` | The ROM pre-stage |
| `test/linux/init/` | Userspace `/init` (`init.c`, and `init_io.c` for the `io` variant) |
| `test/linux/dts/` | Device trees per variant and hart count |
| `test/linux/configs/` | The kernel base configuration and fragments, the OpenSBI and U-Boot configuration |
| `test/linux/patches/`, `test/linux/drivers/` | Kernel and OpenSBI patches, the RERI and DMA engine drivers |

Notes for building:

- The DRAM size must match the `reg` of the device tree memory node and the
  harness DRAM array (32 MiB in the supplied harnesses; the memory node stops
  8 KiB short of it, at the test register).
- Keep `CONFIG_IKCONFIG=y` so that the `.config` of an `Image` can be recovered.
- The script disables the getrandom vDSO in the kernel `Kconfig` because the
  vDSO link rejects the `memcpy` and `memset` calls that gcc generates for it at
  `-Os`. This is harmless:
  the syscall fallback is used.

## Run a boot on the Veryl simulator

Boots are `#[ignore]` tests, so pass `--ignored`. Commands for the 2-wide core:

```bash
veryl test --ignored --test test_w2_linux_n1         # 1 hart
veryl test --ignored --test test_w2_linux_n2         # 2 harts
veryl test --ignored --test test_w2_linux_n4         # 4 harts
veryl test --ignored --test test_w2_linux_io_n1      # with the IOMMU, 1 hart
veryl test --ignored --test test_w2_linux_io_n2      # with the IOMMU, 2 harts
veryl test --ignored --test test_w2_linux_uboot_n1   # through OpenSBI and U-Boot
veryl test --ignored --test test_w2_linux_axi_n1     # 1 hart, AXI responses reordered
```

Test names follow `test_<core>_<target>[_<variant>]_n<harts>`. For the 4-wide
core, replace `w2` by `w4`, for example `test_w4_linux_n4`; the 4-wide core has
the `linux` and `io` boots. Cycle counts are in
[Performance](performance.md).

A boot takes from minutes (one hart) to hours (four harts), and the cycle
counts are in the tens of millions. Progress lines show the cycle
count, retired instructions and the program counter; a boot that is stuck at the
same counters for a long time is not necessarily hung, because the probe prints
only every so many cycles. The run ends with a line `boot: x3=... cycles=<n> ...`
from the harness, which has the exact cycle count, and then the test's own line
ending in `pass=1`. The
test's own cycle counter advances in steps of 10,000, so it is rounded.

Wall-clock time depends on the load of the machine.

## Run a boot on Verilator {#run-a-boot-on-verilator}

The boots on two and four harts and the four-hart litmus tests run on Verilator
through the wrappers in `sim/verilator/`:

| Wrapper | Configuration |
|---|---|
| `tb_w2_linux_n2.sv`, `tb_w4_linux_n2.sv` | `linux`, 2 harts |
| `tb_w2_linux_n4.sv`, `tb_w4_linux_n4.sv` | `linux`, 4 harts |
| `tb_w2_litmus_n4.sv`, `tb_w4_litmus_n4.sv` | Memory-model litmus tests, 4 harts |

```bash
veryl build
verilator --binary --top-module tb_w2_linux_n2 -f heliodor.f \
          sim/verilator/tb_w2_linux_n2.sv \
          +define+HELIODOR_CHK+HELIODOR_OBS \
          --timing -Wno-fatal -O3 -j 4 \
          --Mdir sim/verilator/build_w2_linux_n2 -o tb_w2_linux_n2
sim/verilator/build_w2_linux_n2/tb_w2_linux_n2
```

Pass `+define+HELIODOR_CHK+HELIODOR_OBS` as shown: without the defines the core has
no retire records and the harness cannot check the boot (see
[Getting started](getting-started.md#run-on-verilator)).

The run prints `W2 LINUX(N=2) BOOT PASSED on Verilator (SBI shutdown store)` on
success, with the same cycle count as the Veryl simulator. The 4-hart top-level
modules are large: build them with `-O1 -j 2`, as `-O3` makes Verilator fail.

The wrappers take `-GAXI_SEL=<n>` and `-GAXI_SEED=<n>` to vary the timing of the
testbench's AXI4 memory model: 0 is fixed latency, 1 is slow, 2 adds
backpressure, 3 reorders responses between IDs. Boots must pass with every
setting; the cycle count changes.

## Guest Linux under a hypervisor {#guest-linux-under-a-hypervisor}

`test/hv/` holds a minimal bare-metal type-1 hypervisor that runs in
hypervisor-extended supervisor mode, sets up the second translation stage, and
boots a Linux guest in virtualized supervisor mode. It forwards the guest's SBI
console calls to the real UART and handles the remaining SBI calls itself. It is
the one test that runs the two-stage MMU under load.

The hypervisor sets `hstatus.VGEIN` to 1 and maps guest interrupt file 1 of
hart 0 into the guest at guest physical `0x2800_0000`, and the guest device
tree describes it as the guest's IMSIC, so the guest takes its external
interrupts and IPIs from that file.

| File | Content |
|---|---|
| `hvfw.S` | Minimal M-mode firmware (the boot ROM, `hvfw.hex`) |
| `hv_start.S`, `hv.c`, `hv.ld` | The hypervisor |
| `guest.dts` | Device tree of the guest: 28 MiB of RAM, one hart, an IMSIC, console through SBI only |
| `mkhex.py`, `Makefile` | Assemble `hv_dram.hex` |

The DRAM image is committed, so the test runs without building anything. To
rebuild it from the guest kernel: the `guest` variant of `test/linux/build.sh` is the `linux` kernel with
an `/init` (`init.c` built with `-DGUEST`) that only reports that user space
runs and powers off, and `make -C test/hv` embeds its `Image` with the
hypervisor and the compiled guest device tree (`GUEST=` selects another
`Image`).

```bash
source toolchain/env.sh
test/linux/build.sh guest
make -C test/hv
veryl test --ignored --test test_w2_hvlinux_n1
```

The test passes when the guest reaches its `/init` and the SBI shutdown arrives at
the hypervisor (`x3 == 0xAA`). `test_w4_hvlinux_n1` runs it on the 4-wide core.
Guest physical address `0x8000_0000` maps to host physical `0x8040_0000`; the
hypervisor occupies the first 4 MiB of DRAM.
