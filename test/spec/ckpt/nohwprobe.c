/*
 * QEMU user-mode plugin: fail riscv_hwprobe with ENOSYS, as Linux before 6.4
 * does. QEMU answers it with fast misaligned access and the host CPU's
 * extensions, which would steer glibc's ifuncs to routines that the target
 * system does not pick.
 */
#include <errno.h>
#include <stdbool.h>

#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

#define NR_RISCV_HWPROBE 258

static bool filter(unsigned int vcpu, int64_t nr, uint64_t a1, uint64_t a2, uint64_t a3,
                   uint64_t a4, uint64_t a5, uint64_t a6, uint64_t a7, uint64_t a8,
                   int64_t *ret, void *ud)
{
    if (nr != NR_RISCV_HWPROBE) {
        return false;
    }
    *ret = -ENOSYS;
    return true;
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info,
                                           int argc, char **argv)
{
    qemu_plugin_register_vcpu_syscall_filter_cb(id, filter, NULL);
    return 0;
}
