# Heliodor 7.1 boot through OpenSBI: merged on top of heliodor_kernel_71v.config.
# /init (linux_init_71s.c) checks the SBI services only a standard firmware
# provides: HSM hart stop and start through CPU hotplug, and the SBI PMU
# through perf_event_open. It also injects errors into the RERI banks, which
# the heliodor-reri driver (patches/71s-reri.patch) handles in S-mode, and runs
# a user-space vector self-test (V comes from the base config).

# The vector unaligned-access probe runs in a kthread whose function is __init:
# when it outlives free_initmem it returns into freed text and the kernel oopses.
CONFIG_RISCV_SLOW_VECTOR_UNALIGNED_ACCESS=y
# CONFIG_RISCV_PROBE_VECTOR_UNALIGNED_ACCESS is not set

CONFIG_HOTPLUG_CPU=y
CONFIG_SYSFS=y

CONFIG_PERF_EVENTS=y
CONFIG_RISCV_PMU=y
CONFIG_RISCV_PMU_SBI=y
# CONFIG_RISCV_PMU_LEGACY is not set

CONFIG_HELIODOR_RERI=y

# /init reports through the SBI debug console (hvc0): the UART has no tty driver.
CONFIG_HVC_RISCV_SBI=y

# The command line comes from the DT bootargs, as a standard boot passes it.
CONFIG_CMDLINE=""
# CONFIG_CMDLINE_FORCE is not set

# With sysfs, registering the 256 legacy BSD pty pairs costs as much as the rest
# of the boot; /dev/pts covers every user.
# CONFIG_LEGACY_PTYS is not set
