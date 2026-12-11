# `test/linux/` — Linux boot image build

Regenerates the `test/hex/linux_*.hex` images the Linux boot tests load
(`test_soc_linux_boot`, `_71`, `_71v`, `_71io`, `_71s`, and the SMP variants). The boot
`.hex` are committed (they are test inputs); this directory holds the **sources**
and a reproducible build that uses one pinned toolchain.

```
fw/        linux_boot_fw.S/.ld   firmware (zeroes hart_lottery, sets up CSRs, jumps to kernel)
init/      linux_init.c          userspace /init: sys_write + reboot(POWER_OFF)
           linux_init_vec.c      V-boot /init: runs an RVV self-test, reboots only if correct
           linux_init_dmatest.c  71io /init: checks the dmatest results in the kernel log
           linux_init_71s.c      71s /init: V, SBI HSM, SBI PMU, RERI checks; -DGUEST: the hv guest's /init
drivers/   heliodor-dma.c        dmaengine driver of the SoC DMA engine (copied into the tree)
patches/   <variant>-*.patch     kernel patches build.sh applies for that variant
dts/       heliodor*.dts         device trees (per kernel version / hart count / V)
configs/   heliodor_kernel*.{frag,config}   kernel config fragments / snapshots
build.sh   one-toolchain build of a variant
```

## Quick start

```bash
toolchain/fetch.sh linux && source toolchain/env.sh   # pinned linux-gnu gcc (binutils 2.46)
# put the matching kernel source at test/linux/src/<ver>/ (gitignored), then:
test/linux/build.sh 71v        # variant: 515 | 71 | 71v | 71io | 71s | 71g | 71u
veryl test --ignored --test test_soc_71v_linux_boot    # expect x3 == 0xAA
```

`build.sh` builds /init + initramfs, the kernel `Image`, the DTB, the firmware
hex and the combined kernel+DTB DRAM hex into `test/hex/`.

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
`CONFIG_RISCV_ISA_V=y` survives `olddefconfig`. (Validated: a clean v7.1 tree +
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

- **Prebuilt firmware**: only `linux_boot_fw_71.hex` and `_71v.hex`
  are built from the current `linux_boot_fw.S` (`_71s.hex`, `_71io.hex` and
  `_71u.hex` are the OpenSBI pre-stage). The other `linux_boot_fw*.hex` predate it;
  `fw/patch_pmp_allow_all.sh` added its allow-all PMP entry to them, and
  `fw/patch_hsm_mtime_wait.sh` derives `_4hart_mt` from `_4hart`.
- **DRAM**: firmware @ `0x80000000`; DTB placed at `dtb_addr` (0x80AB9000 for
  v5.15, 0x80300000 for 7.1/7.1v). DRAM size must match the DTS `reg` and the
  harness array.
- **AIA (`71io`, `71s`)**: the 7.1 kernel already holds the IMSIC and APLIC
  drivers (`ARCH_RISCV` selects them). The tests run these images on the AIA
  SoC (`IRQ_ARCH` AIA) with Smrnmi (`RNMI_EN`), as in the SoC's default. The
  OpenSBI pre-stage clears `mstatus.MDT`, sets `mnstatus.NMIE` and puts the
  RNMI handlers at the ROM's vectors.
- **hart_lottery** PA changes every kernel build — `build.sh` reads it from
  `System.map` and passes `-DHART_LOTTERY_PA=` to the firmware (no manual edit).
- **IKCONFIG**: keep `CONFIG_IKCONFIG=y` so a built `Image`'s `.config` is
  recoverable (`IKCFG_ST..IKCFG_ED`, gzip) — an earlier 1-hart config was lost
  because it wasn't enabled.
- **V boot proves the VU end-to-end**: `linux_init_vec.c` reboots only if its
  userspace RVV self-test is correct, so `x3 == 0xAA` means first-use trap → lazy
  enable → context save/restore across syscalls all work. This boot uncovered the
  `sstatus.VS` mask bug (fixed in `src/core/csr.veryl`).
- **IOMMU + DMA (`71io`)**: a 7.1 kernel built from the 71v config without V
  plus `configs/heliodor_kernel_71io.frag` (riscv-iommu, dmatest, the
  `heliodor,dma` driver from `drivers/heliodor-dma.c`, strict IOMMU
  invalidation, the SBI console `hvc0`, the command line from the DT).
  `patches/71io-dma.patch` adds the driver's Kconfig/Makefile entries, moves
  dmatest's initcall (below) and turns on `IOMMU_DMA` for RISC-V when `RISCV_IOMMU` is set: 7.1 enables
  it only on ARM64, x86 and s390, and without it the DMA API gets an identity
  domain, so the IOMMU would never translate. Mainline (7.4) is the same: on
  RISC-V the IOMMU translates only for VFIO and iommufd, so this image runs a
  configuration that mainline does not offer. The DTBs
  (`heliodor_71io*.dts`) are the `71s` ones without Smepmp, Sscofpmf, Zkr,
  the PMU node and RERI, plus the IOMMU and the engine (`iommus` IDs 0 and 1,
  one per channel's device_id), and the dmatest parameters on `bootargs`. The
  image boots through OpenSBI like `71s` (same pre-stage, OpenSBI build and
  DRAM layout, `build_sbi_boot` in `build.sh`). The engine's M page
  (0x10011000, each channel's device_id and PASID, which keep their reset
  values) is hidden from S by an OpenSBI domain in the DT: the
  `opensbi,domain,config` node under `/chosen` holds the domain `linux` (every
  hart, `opensbi-domain` in each cpu node) with a no-access region over the
  page and a full-access region over the rest, and `system-reset-allowed` for
  the SRST shutdown. OpenSBI turns the regions into PMP entries and removes
  the node before passing the DT on. One build writes `linux_boot_fw_71io.hex`,
  `linux_dram_71io.hex` and `linux_dram_71io_2hart.hex`. dmatest runs from its
  initcall (`dmatest.run=1 dmatest.wait=1`); the patch moves it to
  `late_initcall_sync`, since in 7.1 it runs before the deferred probes (the
  APLIC defers on the IMSIC, and the IOMMU and the engine on the APLIC) and
  would find no channel. `linux_init_dmatest.c` polls the kernel log until
  both channels have reported (`wait=1` returns early when the threads have
  not been scheduled yet, as on one hart), then powers off only if the log
  shows the IOMMU probed, the engine in an IOMMU DMA domain and a 0-failure
  summary from both channels, and reboots (a failure code at tohost)
  otherwise.
- **OpenSBI (`71s`)**: 7.1 on the AIA platform with OpenSBI (`OPENSBI_TAG` in
  `build.sh`, generic platform, `fw_dynamic`, cloned into `src/opensbi/`) in
  place of `linux_boot_fw.S`. OpenSBI is built with
  `configs/heliodor_opensbi_defconfig` (only the drivers the DTB needs) and
  `patches/opensbi-*.patch` (one walk of the DT per `reg` lookup instead of
  six, and one search for both IMSICs of an APLIC instead of one per
  level). The ROM holds only `fw/opensbi_prestage.S` (mnstatus.NMIE, the RNMI
  vectors, `fw_dynamic_info` naming the kernel in S, hart 0 as the boot hart
  and no boot banner). DRAM: OpenSBI at 0x80000000, the kernel at
  0x80200000, the DTB at 0x80600000. The kernel is the `71v` config (with V)
  plus `configs/heliodor_kernel_71s.frag` (CPU hotplug, sysfs, the SBI PMU
  driver, the RERI driver). The DTB (`heliodor_71s*.dts`) adds the M-level APLIC and IMSIC
  nodes, V, Smepmp, Sscofpmf and Zkr, a `riscv,pmu` node, and `syscon-poweroff`
  and `syscon-reboot` nodes that write 1 and 3 to 0x81FFE008, the tests'
  tohost. `/init` (`linux_init_71s.c`, built with `-march=rv64gcv`) first runs
  a user-space vector self-test (vle32/vadd.vv/vse32, then vmul.vx after a
  syscall), then takes cpu1 offline and back online
  (SBI HSM) and counts cycles, instructions and branch misses through
  `perf_event_open` (SBI PMU), then injects a CE and a UED into the RERI
  banks and waits for the `heliodor-reri` driver (`drivers/heliodor-reri.c`,
  `patches/71s-reri.patch`, DT node `ras@3040000` on APLIC source 17) to
  count them; the tests' `SEC_EXP` checks that the firmware set mseccfg.MML
  and SSEED and that the kernel read entropy from `seed`. Any failed check
  reboots, which fails the test at once. One kernel and firmware, three DTBs:
  `linux_dram_71s.hex`, `_2hart.hex` and `_4hart.hex` (N=1, 2, 4; the same
  32 MiB memory node). The 4-hart DRAM image also runs under DMA load
  (`test_soc_71s_smp_linux_boot_4hart_ioload`) on a 64 MiB DRAM, whose upper
  half, outside the memory node, takes the load's writes.
- **Hypervisor guest (`71g`)**: the kernel of `test_soc_hvlinux_aia`'s guest.
  The `71s` kernel configuration and patches with `linux_init_71s.c` built
  with `-DGUEST`, which only prints and powers off: the guest has no second
  hart, SBI PMU, RERI banks or V (`test/hv/guest_aia.dts`). `build.sh 71g`
  builds only the Image (`build/71g/kbuild/arch/riscv/boot/Image`);
  `make -C test/hv aia` embeds it with the hypervisor into
  `test/hv/hv_dram_aia.hex`. The PLIC `test_soc_hvlinux` keeps the `71`
  Image with `linux_init.c` (`make -C test/hv GUEST=... GUEST_DTB=...`).
- **U-Boot (`71u`)**: not a gate (`test_soc_71u_linux_boot`). The `71s` boot with U-Boot
  (`UBOOT_TAG` in `build.sh`, `qemu-riscv64_smode_defconfig` plus
  `configs/heliodor_uboot_71u.frag`, cloned into `src/u-boot/`) in S-mode
  between OpenSBI and the kernel. It reuses the `71s` kernel Image (run
  `build.sh 71s` first), DTB and `/init`; U-Boot takes the DTB from OpenSBI
  and runs `booti` on the Image at 0x80200000. U-Boot sits at 0x80800000.
