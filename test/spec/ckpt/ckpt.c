/*
 * QEMU user-mode plugin: take the checkpoints of SimPoint intervals.
 *
 *   qemu-riscv64 -plugin libckpt.so,points=<file>,out=<dir> <binary> <args>
 *
 * <file> has one "id start length" line per checkpoint, start counted in
 * retired instructions from the first one. A checkpoint opens at the first
 * translation block that starts at or after start and closes length
 * instructions later. <dir>/<id>/ then holds
 *
 *   start.regs, end.regs  pc, x1-x31, f0-f31, fcsr and the instruction count
 *   pages.bin             every page the window touches, as it was when the
 *                         window opened: { u64 vaddr; u8 data[4096]; }
 *   sys.txt               the window's syscalls in order:
 *                         "icount nr a0 a1 a2 a3 a4 a5 ret"
 *   sysmem.bin            the memory those syscalls wrote:
 *                         { u64 index; u64 vaddr; u64 len; u8 data[len]; }
 *
 * A page is captured before the first instruction of the window that reads
 * or writes it executes (the address is decoded from the instruction and
 * the registers), so a store never shows through. A syscall's output buffer
 * is captured before the syscall and recorded after it, and so is every
 * captured page that mremap or mmap gives new contents.
 */
#include <glib.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

#define PAGE 4096ULL
#define MAXWIN 8

typedef struct {
    int id;
    uint64_t start, len;
} Point;

typedef struct {
    Point pt;
    uint64_t opened;
    GHashTable *pages; /* vaddr -> 4 KiB copy */
    FILE *sys, *sysmem;
    uint64_t nsys;
} Win;

/* Decoded address source of one memory instruction. */
typedef struct {
    int rs1;
    int64_t imm;
} MemOp;

static Point *points;
static size_t npoints, next_point;
static char *outdir;
static Win win[MAXWIN];
static int nwin;

/*
 * count: instructions retired. trig: raised with count and preset so that it
 * reaches TRIG at the next event (a window opening, or every block while one
 * is open), which gates the block callback; active: a window is open, which
 * gates the per-instruction callbacks.
 */
#define TRIG (1ULL << 62)
static struct qemu_plugin_scoreboard *sb_count, *sb_trig, *sb_active;
static qemu_plugin_u64 count, trig, active;
static uint64_t next_start = UINT64_MAX;

typedef struct {
    uint64_t va, len;
} Block;

static struct qemu_plugin_register *xreg[32], *freg[32], *fcsrreg;

static uint64_t read_reg(struct qemu_plugin_register *r)
{
    g_autoptr(GByteArray) buf = g_byte_array_new();
    uint64_t v = 0;
    if (qemu_plugin_read_register(r, buf)) {
        memcpy(&v, buf->data, buf->len < 8 ? buf->len : 8);
    }
    return v;
}

/* The pc register is not synced at a block callback: pc is the block's. */
static void write_regs(const char *path, uint64_t icount, uint64_t pc)
{
    FILE *f = fopen(path, "w");
    fprintf(f, "icount %" PRIu64 "\npc %016" PRIx64 "\n", icount, pc);
    for (int i = 1; i < 32; i++) {
        fprintf(f, "x%d %016" PRIx64 "\n", i, read_reg(xreg[i]));
    }
    for (int i = 0; i < 32; i++) {
        fprintf(f, "f%d %016" PRIx64 "\n", i, read_reg(freg[i]));
    }
    fprintf(f, "fcsr %016" PRIx64 "\n", read_reg(fcsrreg));
    fclose(f);
}

static char *win_path(Win *w, const char *name)
{
    return g_strdup_printf("%s/%d/%s", outdir, w->pt.id, name);
}

static void capture_page(uint64_t va)
{
    va &= ~(PAGE - 1);
    for (int i = 0; i < nwin; i++) {
        if (g_hash_table_contains(win[i].pages, &va)) {
            continue;
        }
        g_autoptr(GByteArray) buf = g_byte_array_new();
        if (!qemu_plugin_read_memory_vaddr(va, buf, PAGE)) {
            continue;
        }
        uint64_t *key = g_new(uint64_t, 1);
        *key = va;
        g_hash_table_insert(win[i].pages, key, g_memdup2(buf->data, PAGE));
    }
}

static void capture_range(uint64_t va, uint64_t len)
{
    if (len == 0) {
        return;
    }
    for (uint64_t p = va & ~(PAGE - 1); p < va + len; p += PAGE) {
        capture_page(p);
    }
}

static void schedule(unsigned int vcpu, uint64_t now)
{
    next_start = next_point < npoints ? points[next_point].start : UINT64_MAX;
    uint64_t gap = next_start - now;
    qemu_plugin_u64_set(active, vcpu, nwin > 0);
    qemu_plugin_u64_set(trig, vcpu, nwin > 0 || gap == 0 ? TRIG : gap < TRIG ? TRIG - gap : 0);
}

static void open_window(uint64_t now, uint64_t pc)
{
    while (next_point < npoints && points[next_point].start <= now) {
        if (nwin == MAXWIN) {
            fprintf(stderr, "ckpt: more than %d windows open\n", MAXWIN);
            exit(1);
        }
        Win *w = &win[nwin++];
        memset(w, 0, sizeof(*w));
        w->pt = points[next_point++];
        w->opened = now;
        w->pages = g_hash_table_new_full(g_int64_hash, g_int64_equal, g_free, g_free);
        g_autofree char *dir = g_strdup_printf("%s/%d", outdir, w->pt.id);
        g_mkdir_with_parents(dir, 0755);
        g_autofree char *rp = win_path(w, "start.regs");
        write_regs(rp, now, pc);
        g_autofree char *sp = win_path(w, "sys.txt");
        g_autofree char *mp = win_path(w, "sysmem.bin");
        w->sys = fopen(sp, "w");
        w->sysmem = fopen(mp, "wb");
    }
}

/* At exit the registers cannot be read: end.regs then only says so. */
static void close_windows(uint64_t now, uint64_t pc, bool at_exit)
{
    for (int i = 0; i < nwin;) {
        Win *w = &win[i];
        if (!at_exit && now < w->opened + w->pt.len) {
            i++;
            continue;
        }
        g_autofree char *rp = win_path(w, "end.regs");
        if (at_exit) {
            FILE *e = fopen(rp, "w");
            fprintf(e, "icount %" PRIu64 "\nexit\n", now);
            fclose(e);
        } else {
            write_regs(rp, now, pc);
        }
        g_autofree char *pp = win_path(w, "pages.bin");
        FILE *f = fopen(pp, "wb");
        GHashTableIter it;
        gpointer k, v;
        g_hash_table_iter_init(&it, w->pages);
        while (g_hash_table_iter_next(&it, &k, &v)) {
            fwrite(k, 8, 1, f);
            fwrite(v, PAGE, 1, f);
        }
        fclose(f);
        fclose(w->sys);
        fclose(w->sysmem);
        g_hash_table_destroy(w->pages);
        win[i] = win[--nwin];
    }
}

/* Runs before the block's instructions, while count and trig hold their
 * values from before it. */
static void tb_start(unsigned int vcpu, void *udata)
{
    Block *b = udata;
    uint64_t now = qemu_plugin_u64_get(count, vcpu);
    close_windows(now, b->va, false);
    if (now >= next_start) {
        open_window(now, b->va);
    }
    schedule(vcpu, now);
    capture_range(b->va, b->len);
}

static void mem_insn(unsigned int vcpu, void *udata)
{
    MemOp *op = udata;
    uint64_t a = (op->rs1 ? read_reg(xreg[op->rs1]) : 0) + op->imm;
    capture_range(a, 16);
}

static int64_t sext(uint64_t v, int bits)
{
    return (int64_t)(v << (64 - bits)) >> (64 - bits);
}

/* The address source of a load, store or AMO of RV64GC, or false. */
static bool decode_mem(uint32_t in, int size, MemOp *op)
{
    if (size == 4) {
        uint32_t opc = in & 0x7f;
        op->rs1 = (in >> 15) & 31;
        switch (opc) {
        case 0x03: case 0x07:
            op->imm = sext(in >> 20, 12);
            return true;
        case 0x23: case 0x27:
            op->imm = sext(((in >> 25) << 5) | ((in >> 7) & 31), 12);
            return true;
        case 0x2f:
            op->imm = 0;
            return true;
        }
        return false;
    }
    uint32_t q = in & 3, f3 = (in >> 13) & 7;
    if (q == 0 && f3 != 0 && f3 != 4) {
        op->rs1 = 8 + ((in >> 7) & 7);
        if (f3 == 2 || f3 == 6) { /* c.lw, c.sw */
            op->imm = (((in >> 6) & 1) << 2) | (((in >> 10) & 7) << 3) | (((in >> 5) & 1) << 6);
        } else { /* c.fld, c.ld, c.fsd, c.sd */
            op->imm = (((in >> 10) & 7) << 3) | (((in >> 5) & 3) << 6);
        }
        return true;
    }
    if (q == 2 && (f3 == 1 || f3 == 2 || f3 == 3)) { /* c.fldsp, c.lwsp, c.ldsp */
        op->rs1 = 2;
        if (f3 == 2) {
            op->imm = (((in >> 4) & 7) << 2) | (((in >> 12) & 1) << 5) | (((in >> 2) & 3) << 6);
        } else {
            op->imm = (((in >> 5) & 3) << 3) | (((in >> 12) & 1) << 5) | (((in >> 2) & 7) << 6);
        }
        return true;
    }
    if (q == 2 && (f3 == 5 || f3 == 6 || f3 == 7)) { /* c.fsdsp, c.swsp, c.sdsp */
        op->rs1 = 2;
        if (f3 == 6) {
            op->imm = (((in >> 9) & 15) << 2) | (((in >> 7) & 3) << 6);
        } else {
            op->imm = (((in >> 10) & 7) << 3) | (((in >> 7) & 7) << 6);
        }
        return true;
    }
    return false;
}

static void tb_trans(struct qemu_plugin_tb *tb, void *ud)
{
    size_t n = qemu_plugin_tb_n_insns(tb);
    uint64_t va = qemu_plugin_tb_vaddr(tb);

    struct qemu_plugin_insn *last = qemu_plugin_tb_get_insn(tb, n - 1);
    Block *b = g_new(Block, 1);
    b->va = va;
    b->len = qemu_plugin_insn_vaddr(last) + qemu_plugin_insn_size(last) - va;

    /* Registered before the adds, so the check sees the values from before
     * the block. */
    qemu_plugin_register_vcpu_tb_exec_cond_cb(tb, tb_start, QEMU_PLUGIN_CB_R_REGS,
                                              QEMU_PLUGIN_COND_GE, trig, TRIG, b);
    qemu_plugin_register_vcpu_tb_exec_inline_per_vcpu(tb, QEMU_PLUGIN_INLINE_ADD_U64,
                                                      count, n);
    qemu_plugin_register_vcpu_tb_exec_inline_per_vcpu(tb, QEMU_PLUGIN_INLINE_ADD_U64,
                                                      trig, n);
    for (size_t i = 0; i < n; i++) {
        struct qemu_plugin_insn *insn = qemu_plugin_tb_get_insn(tb, i);
        uint32_t raw = 0;
        size_t sz = qemu_plugin_insn_size(insn);
        qemu_plugin_insn_data(insn, &raw, sz < 4 ? sz : 4);
        MemOp op;
        if (!decode_mem(raw, sz, &op)) {
            continue;
        }
        MemOp *p = g_new(MemOp, 1);
        *p = op;
        qemu_plugin_register_vcpu_insn_exec_cond_cb(insn, mem_insn, QEMU_PLUGIN_CB_R_REGS,
                                                    QEMU_PLUGIN_COND_NE, active, 0, p);
    }
}

/* Syscalls that write user memory: the buffer argument and its length
 * (an argument index, or a fixed size when lenarg < 0). */
typedef struct {
    int64_t nr;
    int bufarg, lenarg;
    uint64_t fixed;
} SysOut;

static const SysOut sysout[] = {
    { 63, 1, 2, 0 },     /* read */
    { 67, 1, 2, 0 },     /* pread64 */
    { 17, 0, 1, 0 },     /* getcwd */
    { 78, 2, 3, 0 },     /* readlinkat */
    { 79, 2, -1, 128 },  /* newfstatat */
    { 80, 1, -1, 128 },  /* fstat */
    { 113, 1, -1, 16 },  /* clock_gettime */
    { 153, 0, -1, 32 },  /* times */
    { 160, 0, -1, 390 }, /* uname */
    { 165, 1, -1, 144 }, /* getrusage */
    { 169, 0, -1, 16 },  /* gettimeofday */
    { 179, 0, -1, 112 }, /* sysinfo */
    { 261, 3, -1, 16 },  /* prlimit64 */
    { 278, 0, 1, 0 },    /* getrandom */
    { 291, 4, -1, 256 }, /* statx */
};

static const SysOut *pending;
static uint64_t pend_va, pend_len, pend_args[6];
static int64_t pend_nr;

static void sys_entry(unsigned int vcpu, int64_t nr,
                      uint64_t a1, uint64_t a2, uint64_t a3, uint64_t a4,
                      uint64_t a5, uint64_t a6, uint64_t a7, uint64_t a8, void *ud)
{
    if (nwin == 0) {
        return;
    }
    uint64_t a[6] = { a1, a2, a3, a4, a5, a6 };
    memcpy(pend_args, a, sizeof(a));
    pend_nr = nr;
    pending = NULL;
    for (size_t i = 0; i < G_N_ELEMENTS(sysout); i++) {
        if (sysout[i].nr == nr) {
            pending = &sysout[i];
        }
    }
    if (pending) {
        pend_va = a[pending->bufarg];
        pend_len = pending->lenarg >= 0 ? a[pending->lenarg] : pending->fixed;
        capture_range(pend_va, pend_len);
    }
}

/* mremap and mmap can give a captured page new contents: the page as it is
 * after the syscall is recorded as the syscall's output. A page captured
 * later is captured with its new contents. */
static void remap_pages(Win *w, uint64_t va, uint64_t len)
{
    for (uint64_t p = va & ~(PAGE - 1); p < va + len; p += PAGE) {
        if (!g_hash_table_contains(w->pages, &p)) {
            continue;
        }
        g_autoptr(GByteArray) buf = g_byte_array_new();
        if (!qemu_plugin_read_memory_vaddr(p, buf, PAGE)) {
            continue;
        }
        uint64_t hdr[3] = { w->nsys, p, PAGE };
        fwrite(hdr, 8, 3, w->sysmem);
        fwrite(buf->data, 1, PAGE, w->sysmem);
    }
}

static void sys_ret(unsigned int vcpu, int64_t nr, int64_t ret, void *ud)
{
    if (nwin == 0) {
        return;
    }
    uint64_t now = qemu_plugin_u64_get(count, vcpu);
    uint64_t len = 0;
    g_autoptr(GByteArray) buf = g_byte_array_new();
    if (pending && ret >= 0) {
        len = pending->lenarg >= 0 && (nr == 63 || nr == 67 || nr == 78 || nr == 278)
            ? (uint64_t)ret : pend_len;
        if (len && !qemu_plugin_read_memory_vaddr(pend_va, buf, len)) {
            len = 0;
        }
    }
    for (int i = 0; i < nwin; i++) {
        Win *w = &win[i];
        fprintf(w->sys, "%" PRIu64 " %" PRId64, now - w->opened, nr);
        for (int j = 0; j < 6; j++) {
            fprintf(w->sys, " %" PRIx64, pend_args[j]);
        }
        fprintf(w->sys, " %" PRId64 "\n", ret);
        if (len) {
            uint64_t hdr[3] = { w->nsys, pend_va, len };
            fwrite(hdr, 8, 3, w->sysmem);
            fwrite(buf->data, 1, len, w->sysmem);
        }
        if ((nr == 216 || nr == 222) && ret >= 0) {
            remap_pages(w, (uint64_t)ret, nr == 216 ? pend_args[2] : pend_args[1]);
        }
        w->nsys++;
    }
    pending = NULL;
}

static void vcpu_init(unsigned int vcpu, void *ud)
{
    g_autoptr(GArray) regs = qemu_plugin_get_registers();
    for (guint i = 0; i < regs->len; i++) {
        qemu_plugin_reg_descriptor *d = &g_array_index(regs, qemu_plugin_reg_descriptor, i);
        static const char *xn[32] = {
            "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "fp", "s1", "a0", "a1",
            "a2", "a3", "a4", "a5", "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
            "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6" };
        static const char *fn[32] = {
            "ft0", "ft1", "ft2", "ft3", "ft4", "ft5", "ft6", "ft7", "fs0", "fs1", "fa0",
            "fa1", "fa2", "fa3", "fa4", "fa5", "fa6", "fa7", "fs2", "fs3", "fs4", "fs5",
            "fs6", "fs7", "fs8", "fs9", "fs10", "fs11", "ft8", "ft9", "ft10", "ft11" };
        for (int r = 0; r < 32; r++) {
            if (!strcmp(d->name, xn[r])) {
                xreg[r] = d->handle;
            }
            if (!strcmp(d->name, fn[r])) {
                freg[r] = d->handle;
            }
        }
        if (!strcmp(d->name, "fcsr")) {
            fcsrreg = d->handle;
        }
    }
    for (int r = 1; r < 32; r++) {
        if (!xreg[r] || !freg[r]) {
            fprintf(stderr, "ckpt: register %d not found\n", r);
            exit(1);
        }
    }
    if (!fcsrreg) {
        fprintf(stderr, "ckpt: fcsr not found\n");
        exit(1);
    }
    schedule(vcpu, 0);
}

static void at_exit(void *ud)
{
    close_windows(qemu_plugin_u64_get(count, 0), 0, true);
}

static int cmp_point(const void *a, const void *b)
{
    const Point *x = a, *y = b;
    return x->start < y->start ? -1 : x->start > y->start;
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info,
                                           int argc, char **argv)
{
    const char *pfile = NULL;
    for (int i = 0; i < argc; i++) {
        g_auto(GStrv) kv = g_strsplit(argv[i], "=", 2);
        if (!strcmp(kv[0], "points")) {
            pfile = g_strdup(kv[1]);
        } else if (!strcmp(kv[0], "out")) {
            outdir = g_strdup(kv[1]);
        }
    }
    if (!pfile || !outdir) {
        fprintf(stderr, "ckpt: needs points=<file>,out=<dir>\n");
        return -1;
    }
    FILE *f = fopen(pfile, "r");
    if (!f) {
        return -1;
    }
    Point p;
    while (fscanf(f, "%d %" SCNu64 " %" SCNu64, &p.id, &p.start, &p.len) == 3) {
        points = g_renew(Point, points, npoints + 1);
        points[npoints++] = p;
    }
    fclose(f);
    qsort(points, npoints, sizeof(Point), cmp_point);

    sb_count = qemu_plugin_scoreboard_new(sizeof(uint64_t));
    sb_trig = qemu_plugin_scoreboard_new(sizeof(uint64_t));
    sb_active = qemu_plugin_scoreboard_new(sizeof(uint64_t));
    count = qemu_plugin_scoreboard_u64(sb_count);
    trig = qemu_plugin_scoreboard_u64(sb_trig);
    active = qemu_plugin_scoreboard_u64(sb_active);

    qemu_plugin_register_vcpu_init_cb(id, vcpu_init, NULL);
    qemu_plugin_register_vcpu_tb_trans_cb(id, tb_trans, NULL);
    qemu_plugin_register_vcpu_syscall_cb(id, sys_entry, NULL);
    qemu_plugin_register_vcpu_syscall_ret_cb(id, sys_ret, NULL);
    qemu_plugin_register_atexit_cb(id, at_exit, NULL);
    return 0;
}
