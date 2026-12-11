# Heliodor 7.1 IOMMU + DMA boot: merged on top of heliodor_kernel_71v.config.
# The 71io variant boots through OpenSBI on the AIA platform with the RISC-V
# IOMMU in front of the SoC DMA engine; dmatest runs at boot through the
# heliodor-dma driver and /init (linux_init_dmatest.c) checks its results.

# The AIA images run without V.
# CONFIG_RISCV_ISA_V is not set

# RISC-V IOMMU (platform driver, wire-signaled interrupts). IOMMU_DMA is
# enabled for RISC-V by patches/71io-dma.patch, so the DMA API maps
# through a translated domain; strict mode invalidates the IOTLB on every unmap.
CONFIG_IOMMU_SUPPORT=y
CONFIG_RISCV_IOMMU=y
CONFIG_IOMMU_DEFAULT_DMA_STRICT=y

# dmaengine, the SoC DMA engine driver and the built-in dmatest client.
CONFIG_DMADEVICES=y
CONFIG_HELIODOR_DMA=y
CONFIG_DMATEST=y

# dmatest starts from its initcall (moved to late_initcall_sync by the patch,
# after the deferred probes of the IOMMU and the engine). Its parameters are on
# the DT bootargs: wait=1 holds back /init when the threads already run, and
# /init polls the log for the summaries in any case. Each of the two channels
# runs one thread of 16 copies of up to 2 KiB.

# /init reports through the SBI debug console (hvc0): the UART has no tty driver.
CONFIG_HVC_RISCV_SBI=y

# The command line comes from the DT bootargs, as a standard boot passes it.
CONFIG_CMDLINE=""
# CONFIG_CMDLINE_FORCE is not set
