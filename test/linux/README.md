# `test/linux/` — Linux boot image build

Regenerates the `test/hex/linux_*.hex` images the Linux boot tests load
(`test_w2_linux_n1`, `test_w2_linux_io_n1`, `test_w2_linux_uboot_n1`, the
SMP and W4 variants). The kernel release is `KERNEL_TAG` in `build.sh`. The boot
`.hex` are committed (they are test inputs); this directory holds the **sources**
and a reproducible build that uses one pinned toolchain.

```
fw/        opensbi_prestage.S    ROM pre-stage: sets up the harts and enters OpenSBI
init/      init.c                linux /init: V, SBI HSM, SBI PMU, RERI checks; -DGUEST: the hv guest's /init
           init_io.c             io /init: checks the dmatest results in the kernel log
drivers/   heliodor-reri.c       RERI driver (linux, guest; copied into the tree)
           heliodor-dma.c        dmaengine driver of the SoC DMA engine (io; copied into the tree)
patches/   linux-reri.patch      kernel patch of linux and guest
           linux-dma.patch       kernel patch of io
           opensbi-*.patch       OpenSBI patches
dts/       linux_n{1,2,4}.dts    device trees of linux (per hart count)
           linux_io_n{1,2}.dts   device trees of io
configs/   kernel_base.config    base kernel config snapshot
           kernel{,_io}.frag     per-variant kernel fragments
           opensbi_defconfig, uboot.frag
build.sh   one-toolchain build of a variant
```

## Quick start

```bash
toolchain/fetch.sh linux && source toolchain/env.sh   # pinned linux-gnu gcc (binutils 2.46)
# put the kernel source of KERNEL_TAG at test/linux/src/<KERNEL_TAG>/ (gitignored), then:
test/linux/build.sh linux      # variant: linux | io | guest | uboot
veryl test --ignored --test test_w2_linux_n1    # pass = SBI shutdown
```

`build.sh` builds /init + initramfs, the kernel `Image`, the DTB, OpenSBI,
the ROM pre-stage hex and the combined OpenSBI+kernel+DTB DRAM hex into
`test/hex/`.

## Stable single-toolchain (the ld-version fix)

A `CONFIG_RISCV_ISA_V=y` kernel needs three things at once: RVV `as`,
`ld -shared` (vDSO), and `ld` ≥ 2.38 (Kconfig `TOOLCHAIN_HAS_V`). The old
environment only had an **elf** gcc (binutils 2.43, no `-shared`) and an **old
linux-gnu** (binutils 2.37, no RVV `as`, fails the LD gate), which forced an
elf-CC + linux-LD **mix** plus two kernel Kconfig patches
(`VDSO_GETRANDOM`/`-mno-relax`, and dropping the `TOOLCHAIN_HAS_V` LD-version
`depends on`).

**The pinned `toolchain/linux` (riscv-collab 2026.06.06, GCC 16 / binutils
2.46) has all three.** So `build.sh` uses one `CROSS_COMPILE` with **no `LD=`
override and no `TOOLCHAIN_HAS_V` LD-version patch** — `ld` 2.46 ≥ 23800, so
`CONFIG_RISCV_ISA_V=y` survives `olddefconfig`. (Validated: a clean kernel tree +
the pinned toolchain keeps `CONFIG_TOOLCHAIN_HAS_V=y` with the Kconfig
unpatched, and the built V kernel boots on heliodor to `x3 == 0xAA`.)

**One workaround remains, and it is NOT an ld issue:** `build.sh` gates
`VDSO_GETRANDOM` off in `arch/riscv/Kconfig`. At `-Os`
(`CONFIG_CC_OPTIMIZE_FOR_SIZE`) gcc turns the unaligned `__builtin_memcpy`
accesses of `lib/vdso/getrandom.c` into `memcpy` and `memset` calls →
`R_RISCV_JUMP_SLOT` dynamic relocs, which the vDSO link rejects (`dynamic
relocations are not supported`). At `-O2` gcc inlines them. `-mno-relax` does **not** fix this (it is a gcc-codegen issue, not
the old as/ld relax mismatch). Disabling the getrandom vDSO is harmless (the
syscall fallback is used). `-mno-relax` is still needed on the freestanding
`/init` (a `-nostartfiles` binary never inits `gp`).

> Net vs. the old setup: the elf/linux **mix** and the **TOOLCHAIN_HAS_V
> LD-version patch** are gone (the ld-version problem is solved); only the
> getrandom-vDSO gate (a gcc-codegen workaround) survives. The full history of
> the old mixed-toolchain recipe + symptom→cause table is in git
> (`doc/linux_boot_hex_build.md` before this commit).

## Key facts

- **Firmware ROM**: `linux_rom.hex` (linux and io) and `linux_uboot_rom.hex`
  are the OpenSBI pre-stage (`fw/opensbi_prestage.S`).
- **DRAM**: OpenSBI @ `0x80000000`, the kernel @ `0x80200000`, the DTB @
  `0x80600000`. DRAM size must match the DTS `reg` and the harness array.
- **AIA (`linux`, `io`)**: the kernel already holds the IMSIC and APLIC
  drivers (`ARCH_RISCV` selects them). The tests run these images on the AIA
  SoC (`IRQ_ARCH` AIA) with Smrnmi (`RNMI_EN`), as in the SoC's default. The
  OpenSBI pre-stage clears `mstatus.MDT`, sets `mnstatus.NMIE` and puts the
  RNMI handlers at the ROM's vectors.
- **IKCONFIG**: keep `CONFIG_IKCONFIG=y` so a built `Image`'s `.config` is
  recoverable (`IKCFG_ST..IKCFG_ED`, gzip) — an earlier 1-hart config was lost
  because it wasn't enabled.
- **V boot proves the VU end-to-end**: `init.c` powers off only if its
  userspace RVV self-test is correct, so a pass means first-use trap → lazy
  enable → context save/restore across syscalls all work. This boot uncovered the
  `sstatus.VS` mask bug (fixed in `src/core/csr.veryl`).
- **IOMMU + DMA (`io`)**: the kernel built from `configs/kernel_base.config`
  without V plus `configs/kernel_io.frag` (riscv-iommu, dmatest, the
  `heliodor,dma` driver from `drivers/heliodor-dma.c`, strict IOMMU
  invalidation, the SBI console `hvc0`, the command line from the DT).
  `patches/linux-dma.patch` adds the driver's Kconfig/Makefile entries, moves
  dmatest's initcall (below) and turns on `IOMMU_DMA` for RISC-V when `RISCV_IOMMU` is set: the kernel of
  `KERNEL_TAG` enables it only on ARM64, x86 and s390, and without it the DMA API gets an identity
  domain, so the IOMMU would never translate. Mainline (7.4) is the same: on
  RISC-V the IOMMU translates only for VFIO and iommufd, so this image runs a
  configuration that mainline does not offer. The DTBs
  (`linux_io_n*.dts`) are the `linux` ones without Smepmp, Sscofpmf, Zkr,
  the PMU node and RERI, plus the IOMMU and the engine (`iommus` IDs 0 and 1,
  one per channel's device_id), and the dmatest parameters on `bootargs`. The
  image boots through OpenSBI like `linux` (same pre-stage, OpenSBI build and
  DRAM layout, `build_sbi_boot` in `build.sh`). The engine's M page
  (0x10011000, each channel's device_id and PASID, which keep their reset
  values) is hidden from S by an OpenSBI domain in the DT: the
  `opensbi,domain,config` node under `/chosen` holds the domain `linux` (every
  hart, `opensbi-domain` in each cpu node) with a no-access region over the
  page and a full-access region over the rest, and `system-reset-allowed` for
  the SRST shutdown. OpenSBI turns the regions into PMP entries and removes
  the node before passing the DT on. One build writes `linux_rom.hex` (the
  same file as linux's), `linux_io_n1.hex` and `linux_io_n2.hex`. dmatest runs from its
  initcall (`dmatest.run=1 dmatest.wait=1`); the patch moves it to
  `late_initcall_sync`, since in this kernel it runs before the deferred probes (the
  APLIC defers on the IMSIC, and the IOMMU and the engine on the APLIC) and
  would find no channel. `init_io.c` polls the kernel log until
  both channels have reported (`wait=1` returns early when the threads have
  not been scheduled yet, as on one hart), then powers off only if the log
  shows the IOMMU probed, the engine in an IOMMU DMA domain and a 0-failure
  summary from both channels, and reboots (a failure code at tohost)
  otherwise.
- **OpenSBI (`linux`)**: the kernel on the AIA platform with OpenSBI
  (`OPENSBI_TAG` in `build.sh`, generic platform, `fw_dynamic`, cloned into
  `src/opensbi/`). OpenSBI is built with
  `configs/opensbi_defconfig` (only the drivers the DTB needs) and
  `patches/opensbi-*.patch` (one walk of the DT per `reg` lookup instead of
  six, and one search for both IMSICs of an APLIC instead of one per
  level). The ROM holds only `fw/opensbi_prestage.S` (mnstatus.NMIE, the RNMI
  vectors, `fw_dynamic_info` naming the kernel in S, hart 0 as the boot hart
  and no boot banner). DRAM: OpenSBI at 0x80000000, the kernel at
  0x80200000, the DTB at 0x80600000. The kernel is `configs/kernel_base.config` (with V)
  plus `configs/kernel.frag` (CPU hotplug, sysfs, the SBI PMU
  driver, the RERI driver). The DTB (`linux_n*.dts`) adds the M-level APLIC and IMSIC
  nodes, V, Smepmp, Sscofpmf and Zkr, a `riscv,pmu` node, and `syscon-poweroff`
  and `syscon-reboot` nodes that write 1 and 3 to 0x81FFE008, the tests'
  tohost. `/init` (`init.c`, built with `-march=rv64gcv`) first runs
  a user-space vector self-test (vle32/vadd.vv/vse32, then vmul.vx after a
  syscall), then takes cpu1 offline and back online
  (SBI HSM) and counts cycles, instructions and branch misses through
  `perf_event_open` (SBI PMU), then injects a CE and a UED into the RERI
  banks and waits for the `heliodor-reri` driver (`drivers/heliodor-reri.c`,
  `patches/linux-reri.patch`, DT node `ras@3040000` on APLIC source 17) to
  count them; the tests' `SEC_EXP` checks that the firmware set mseccfg.MML
  and SSEED and that the kernel read entropy from `seed`. Any failed check
  reboots, which fails the test at once. One kernel and firmware, three DTBs:
  `linux_n1.hex`, `linux_n2.hex` and `linux_n4.hex` (N=1, 2, 4; the same
  32 MiB memory node). The 4-hart DRAM image also runs under DMA load
  (`test_w2_linux_ioload_n4`) on a 64 MiB DRAM, whose upper
  half, outside the memory node, takes the load's writes.
- **Hypervisor guest (`guest`)**: the kernel of `test_w2_hvlinux_n1`'s guest.
  The `linux` kernel configuration and patches with `init.c` built
  with `-DGUEST`, which only prints and powers off: the guest has no second
  hart, SBI PMU, RERI banks or V (`test/hv/guest.dts`). `build.sh guest`
  builds only the Image (`build/guest/kbuild/arch/riscv/boot/Image`);
  `make -C test/hv` embeds it with the hypervisor into
  `test/hv/hv_dram.hex`.
- **U-Boot (`uboot`)**: not a gate (`test_w2_linux_uboot_n1`). The `linux` N=1 boot with U-Boot
  (`UBOOT_TAG` in `build.sh`, `qemu-riscv64_smode_defconfig` plus
  `configs/uboot.frag`, cloned into `src/u-boot/`) in S-mode
  between OpenSBI and the kernel. It reuses the `linux` kernel Image (run
  `build.sh linux` first), the `linux_n1.dts` DTB and `/init`; U-Boot takes the DTB from OpenSBI
  and runs `booti` on the Image at 0x80200000. U-Boot sits at 0x80800000.
  One build writes `linux_uboot_rom.hex` and `linux_uboot_n1.hex`.
