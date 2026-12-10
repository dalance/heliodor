# U-Boot for the 71u boot (OpenSBI fw_dynamic -> U-Boot in S-mode -> Linux 7.1):
# merged on top of qemu-riscv64_smode_defconfig. U-Boot takes its control DTB
# from OpenSBI (a1) and boots the kernel Image already in DRAM with booti;
# everything that probes or scans devices the SoC does not have is off.

# Layout: the kernel sits at its text_offset (0x80200000), where booti
# leaves it, and U-Boot runs from 0x80800000, past the DTB at 0x80600000,
# with its early stack and malloc just below. After relocation U-Boot lives
# at the top of the 32 MiB memory node.
CONFIG_TEXT_BASE=0x80800000
CONFIG_CUSTOM_SYS_INIT_SP_ADDR=0x80800000
CONFIG_SYS_LOAD_ADDR=0x80200000
CONFIG_SYS_MALLOC_LEN=0x200000

CONFIG_BOOTDELAY=0
CONFIG_USE_BOOTCOMMAND=y
CONFIG_BOOTCOMMAND="booti 0x80200000 - ${fdtcontroladdr}"
# CONFIG_USE_PREBOOT is not set
# CONFIG_DISTRO_DEFAULTS is not set
# CONFIG_BOOTSTD is not set
# CONFIG_EFI_LOADER is not set
# CONFIG_FIT is not set
CONFIG_ENV_IS_NOWHERE=y
# CONFIG_PRE_CONSOLE_BUFFER is not set
# CONFIG_DISPLAY_CPUINFO is not set
# CONFIG_DISPLAY_BOARDINFO is not set

# No USB, video, flash or PCI. The board's distro boot environment
# (include/configs/qemu-riscv.h) does not compile without NVMe, SCSI, virtio
# and DHCP, so those stay built; with no device nodes for them in the DTB and
# booti as the boot command, nothing probes or scans them.
# CONFIG_PCI is not set
# CONFIG_USB is not set
# CONFIG_VIDEO is not set
# CONFIG_AHCI is not set
# CONFIG_UFS is not set
# CONFIG_MTD is not set
# CONFIG_DM_MTD is not set
# CONFIG_CFI_FLASH is not set
# CONFIG_MTD_NOR_FLASH is not set
# CONFIG_DOS_PARTITION is not set
# CONFIG_ISO_PARTITION is not set
# CONFIG_EFI_PARTITION is not set
# CONFIG_CMD_PART is not set
# CONFIG_CMD_EXT4 is not set
# CONFIG_CMD_FAT is not set
# CONFIG_CMD_FS_GENERIC is not set
# CONFIG_FS_FAT is not set
# CONFIG_CMD_PCI is not set
# CONFIG_DM_RTC is not set

# The kernel is the only S-mode reader of the Zkr seed the boot checks.
# CONFIG_DM_RNG is not set
# CONFIG_RNG_RISCV_ZKR is not set

# Console: the ns16550 only.
# CONFIG_HTIF_CONSOLE is not set
# CONFIG_SIFIVE_SERIAL is not set

# CONFIG_SMP is not set
# CONFIG_UNIT_TEST is not set
# CONFIG_CMD_BOOTEFI_SELFTEST is not set
# CONFIG_CMD_NVEDIT_EFI is not set
# CONFIG_CMD_SPAWN is not set
# CONFIG_UTHREAD is not set

# Host tools that need gnutls or OpenSSL headers the build host may lack.
# CONFIG_TOOLS_MKEFICAPSULE is not set
# CONFIG_TOOLS_LIBCRYPTO is not set
