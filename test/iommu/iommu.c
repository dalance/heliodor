/* IOMMU directed test on hart 0, with DMA channel 0 as the requester
 * (its DEVID and PASID set from the M page). The program builds the device
 * directory, process directory, page tables and MSI page table itself.
 *
 *   1 reset values; the command and fault queues come on
 *   2 Bare: a copy passes through
 *   3 Off: the descriptor fetch faults (256)
 *   4 1LVL, first stage: a copy through 4 KiB pages; the HPM counts;
 *     a device ID too wide for 1LVL (260)
 *   5 the same copy hits the DDTC and the IOTLB; a 64 KiB NAPOT page
 *     and a 2 MiB page, and faults for a bad NAPOT PTE and a misaligned
 *     2 MiB page
 *   6 first-stage faults: A clear (13), read-only write (15), invalid PTE
 *     (13), invalid DC (258), misconfigured DC (259), DTF (no record),
 *     PASID without PDTV (260)
 *   7 IOTINVAL.VMA: a changed PTE is used only after the invalidation
 *   8 2LVL, two stages (Sv39x4 with 4 KiB and 1 GiB G-stage pages)
 *   9 G-stage faults: a read-only GPA written (23) and an unmapped
 *     first-stage table (21, implicit)
 *  10 PD8: a PASID through the PDT, an invalid PC (266), no PASID with
 *     DPE clear (first stage Bare), IODIR.INVAL_PDT, IODIR.INVAL_DDT,
 *     IOTINVAL.GVMA
 *  11 IOFENCE.C: the AV write, and WSI through the APLIC (source 14)
 *  12 MSI flat translation: the engine's MSI reaches the IMSIC and the hart
 *     takes the interrupt; an invalid MSI PTE (262)
 *  13 HPM: a counter overflow interrupt (source 16), inhibit, iohpmcycles
 *  14 a fault-queue interrupt (source 15)
 *  15 the page walk cache: a cached first-stage level-1 PTE serves a
 *     later miss until IOTINVAL.VMA (by PSCID, and by an address under
 *     it); a G-stage level-1 PTE and the G-stage TLB until
 *     IOTINVAL.GVMA; IOTINVAL.VMA of an address inside a 2 MiB page drops
 *     the page's IOTLB entry; a prefetched translation until IOTINVAL.VMA
 *  16 3LVL; an illegal command sets cmd_ill
 *
 * A failed check prints the line, the value and the expected value on the
 * UART and writes tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;
typedef uint32_t u32;

#define IOMMU   0x03010000UL
#define DMA_S   0x10010000UL
#define DMA_M   0x10011000UL
#define APLIC_M 0x0C000000UL
#define UART    0x10000000UL

#define CAPS     0x00
#define FCTL     0x08
#define DDTP     0x10
#define CQB      0x18
#define CQH      0x20
#define CQT      0x24
#define FQB      0x28
#define FQH      0x30
#define FQT      0x34
#define CQCSR    0x48
#define FQCSR    0x4c
#define IPSR     0x54
#define COUNTOVF 0x58
#define COUNTINH 0x5c
#define HPMCYC   0x60
#define HPMCTR(n) (0x68 + 8 * ((n) - 1))
#define HPMEVT(n) (0x160 + 8 * ((n) - 1))
#define ICVEC    0x2f8

#define M_OFF  0
#define M_BARE 1
#define M_1LVL 2
#define M_2LVL 3
#define M_3LVL 4

#define CH0     DMA_S
#define CTRL    0x00
#define STATUS  0x08
#define DESC    0x10
#define MSIADDR 0x20
#define MSIDATA 0x28
#define BYTES   0x40
#define REQS    0x50
#define XWAIT   0x68
#define C_START 1
#define C_MSIE  4
#define ST_DONE 2
#define ST_ERR(resp, where) (4 | ((resp) << 4) | ((where) << 8))
#define SLVERR  2
#define W_DESC  0
#define W_RD    1
#define W_WR    2
#define W_MSI   3

#define PTE_V 0x01
#define PTE_R 0x02
#define PTE_W 0x04
#define PTE_U 0x10
#define PTE_A 0x40
#define PTE_D 0x80
#define PTE_N (1UL << 63)
#define LEAF  (PTE_V | PTE_R | PTE_W | PTE_U | PTE_A | PTE_D)
#define LEAF_RO (PTE_V | PTE_R | PTE_U | PTE_A)

#define TT_RD 2
#define TT_WR 3

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c

#define SRC_SRC  14 /* IOMMU wire 0 */

#define TABLES 0x80100000UL
#define CQ_A   0x800f0000UL
#define FQ_A   0x800f1000UL
#define FLAG   0x800f2000UL
#define BUF    0x80200000UL
#define BUFP(n) (BUF + 0x1000UL * (n))
/* GPA = SPA - GOFF for the guest's low gigabyte. */
#define GOFF   0x80000000UL

#define csrw(csr, v) __asm__ volatile("csrw %0, %1" ::"i"(csr), "r"(v))
#define csrr(csr) ({ u64 _v; __asm__ volatile("csrr %0, %1" : "=r"(_v) : "i"(csr)); _v; })
#define csrs(csr, v) __asm__ volatile("csrs %0, %1" ::"i"(csr), "r"(v))

extern volatile u64 tohost;
volatile u64 tohost __attribute__((section(".tohost")));
volatile u64 irq_seen;

static int step;

static inline void fence(void) { __asm__ volatile("fence iorw, iorw" ::: "memory"); }
static inline void w64(u64 a, u64 v) { *(volatile u64 *)a = v; }
static inline u64 r64(u64 a) { return *(volatile u64 *)a; }
static inline void w32(u64 a, u32 v) { *(volatile u32 *)a = v; }
static inline u32 r32(u64 a) { return *(volatile u32 *)a; }
#define IW64(o, v) w64(IOMMU + (o), v)
#define IR64(o) r64(IOMMU + (o))
#define IW32(o, v) w32(IOMMU + (o), v)
#define IR32(o) r32(IOMMU + (o))

static void puthex(u64 v)
{
    for (int s = 60; s >= 0; s -= 4) {
        int d = (v >> s) & 15;
        *(volatile uint8_t *)UART = d < 10 ? '0' + d : 'a' + d - 10;
    }
    *(volatile uint8_t *)UART = '\n';
}

static void __attribute__((noreturn)) fail(u64 line, u64 got, u64 exp)
{
    puthex(line);
    puthex(got);
    puthex(exp);
    tohost = ((u64)step << 8) | 0xf0;
    for (;;)
        ;
}

#define CHECK(x, v)                                  \
    do {                                             \
        u64 _x = (x), _v = (v);                      \
        if (_x != _v)                                \
            fail(__LINE__, _x, _v);                  \
    } while (0)

static void zero(u64 a, u64 n)
{
    for (u64 i = 0; i < n; i += 8)
        w64(a + i, 0);
}

static void fill_pat(u64 a, u64 n, u64 pat)
{
    for (u64 i = 0; i < n; i += 8)
        w64(a + i, pat | (a + i));
}

static void check_pat(u64 a, u64 n, u64 pat, u64 src)
{
    for (u64 i = 0; i < n; i += 8)
        CHECK(r64(a + i), pat | (src + i));
}

/* ---------------------------------------------------------------- tables */
static u64 pool = TABLES;

static u64 alloc_pages(u64 n, u64 align)
{
    pool = (pool + align - 1) & ~(align - 1);
    u64 p = pool;
    pool += n * 0x1000;
    zero(p, n * 0x1000);
    return p;
}

static u64 pte_of(u64 pa, u64 flags) { return ((pa >> 12) << 10) | flags; }

/* The PTE slot for va at level 0 (or level lvl) of the table at root (an
 * SPA); next-level pointers are stored as root-relative addresses, i.e.
 * SPA - toff. x4 is the Sv39x4 root. */
static u64 slot(u64 root, u64 va, int lvl, int x4, u64 toff)
{
    u64 t = root;
    for (int l = 2; l > lvl; l--) {
        u64 idx = (x4 && l == 2) ? (va >> 30) & 0x7ff : (va >> (12 + 9 * l)) & 0x1ff;
        u64 e = t + idx * 8;
        if (!(r64(e) & PTE_V))
            w64(e, pte_of(alloc_pages(1, 0x1000) - toff, PTE_V));
        t = ((r64(e) >> 10) << 12) + toff;
    }
    u64 idx = (x4 && lvl == 2) ? (va >> 30) & 0x7ff : (va >> (12 + 9 * lvl)) & 0x1ff;
    return t + idx * 8;
}

static void map4k(u64 root, u64 va, u64 pa, u64 flags, int x4, u64 toff)
{
    w64(slot(root, va, 0, x4, toff), pte_of(pa, flags));
}

static void map1g(u64 root, u64 va, u64 pa, u64 flags, int x4)
{
    w64(slot(root, va, 2, x4, 0), pte_of(pa, flags));
}

/* The device directory and its contexts (extended format). */
static u64 ddt_root;

static u64 dc_slot(int mode, u64 did)
{
    u64 t = ddt_root;
    if (mode == M_3LVL) {
        u64 e = t + ((did >> 15) & 0x1ff) * 8;
        if (!(r64(e) & 1))
            w64(e, pte_of(alloc_pages(1, 0x1000), 1));
        t = (r64(e) >> 10) << 12;
    }
    if (mode >= M_2LVL) {
        u64 e = t + ((did >> 6) & 0x1ff) * 8;
        if (!(r64(e) & 1))
            w64(e, pte_of(alloc_pages(1, 0x1000), 1));
        t = (r64(e) >> 10) << 12;
    }
    return t + (did & 0x3f) * 64;
}

#define TC_V    1
#define TC_ATS  2
#define TC_DTF  0x10
#define TC_PDTV 0x20
#define TC_DPE  0x200
#define SV39    (8UL << 60)
#define PD8     (1UL << 60)
#define FLAT    (1UL << 60)

static void dc_set(int mode, u64 did, u64 tc, u64 gat, u64 pscid, u64 fsc, u64 msip, u64 mask, u64 pat)
{
    u64 a = dc_slot(mode, did);
    w64(a + 8, gat);
    w64(a + 16, pscid << 12);
    w64(a + 24, fsc);
    w64(a + 32, msip);
    w64(a + 40, mask);
    w64(a + 48, pat);
    w64(a + 56, 0);
    w64(a, tc);
}

static u64 atp(u64 root, u64 mode) { return mode | (root >> 12); }
static u64 gatp(u64 root, u64 gscid) { return SV39 | (gscid << 44) | (root >> 12); }

static void set_mode(int mode)
{
    IW64(DDTP, M_BARE);
    if (mode != M_BARE)
        IW64(DDTP, (mode == M_OFF ? 0 : ddt_root >> 2) | mode);
    CHECK(IR64(DDTP), (mode > M_BARE ? ddt_root >> 2 : 0) | mode);
}

/* ---------------------------------------------------------------- queues */
static u32 cq_tail, fq_head;

static void cmd(u64 d0, u64 d1)
{
    w64(CQ_A + 16 * cq_tail, d0);
    w64(CQ_A + 16 * cq_tail + 8, d1);
    cq_tail = (cq_tail + 1) & 63;
    fence();
    IW32(CQT, cq_tail);
    for (int i = 0; i < 20000; i++) {
        if (IR32(CQH) == cq_tail)
            break;
        if (IR32(CQCSR) & 0x700)
            break;
    }
    CHECK(IR32(CQCSR) & 0x700, 0);
    CHECK(IR32(CQH), cq_tail);
    fence();
}

#define IOTINVAL_VMA(av, pscv, pscid, gv, gscid) \
    (1UL | ((u64)(av) << 10) | ((u64)(pscid) << 12) | ((u64)(pscv) << 32) | ((u64)(gv) << 33) | ((u64)(gscid) << 44))
#define IOTINVAL_GVMA(gv, gscid) (1UL | (1UL << 7) | ((u64)(gv) << 33) | ((u64)(gscid) << 44))
#define IODIR_DDT(dv, did) (3UL | ((u64)(dv) << 33) | ((u64)(did) << 40))
#define IODIR_PDT(did, pid) (3UL | (1UL << 7) | ((u64)(pid) << 12) | (1UL << 33) | ((u64)(did) << 40))
#define IOFENCE(av, wsi, data) (2UL | ((u64)(av) << 10) | ((u64)(wsi) << 11) | (3UL << 12) | ((u64)(data) << 32))

static void iofence(void)
{
    w64(FLAG, 0);
    fence();
    cmd(IOFENCE(1, 0, 0x600d), FLAG >> 2);
    CHECK(r32(FLAG), 0x600d);
}

static void inval_all(void)
{
    cmd(IOTINVAL_VMA(0, 0, 0, 0, 0), 0);
    cmd(IOTINVAL_GVMA(0, 0), 0);
    cmd(IODIR_DDT(0, 0), 0);
    iofence();
}

static void fault_expect(u64 cause, u64 did, u64 pv, u64 pid, u64 ttyp, u64 iotval, u64 iotval2)
{
    for (int i = 0; i < 20000 && IR32(FQT) == fq_head; i++)
        ;
    CHECK(IR32(FQT), (fq_head + 1) & 63);
    fence();
    u64 r = FQ_A + 32 * fq_head;
    u64 h = r64(r);
    CHECK(h & 0xfff, cause);
    CHECK((h >> 12) & 0xfffff, pid);
    CHECK((h >> 32) & 3, pv);
    CHECK((h >> 34) & 0x3f, ttyp);
    CHECK(h >> 40, did);
    CHECK(r64(r + 8), 0);
    CHECK(r64(r + 16), iotval);
    CHECK(r64(r + 24), iotval2);
    fq_head = (fq_head + 1) & 63;
    IW32(FQH, fq_head);
}

static void no_fault(void) { CHECK(IR32(FQT), fq_head); }

/* ------------------------------------------------------------------- DMA */
struct desc {
    u64 next, ctrl, src, dst, len, stride, pat, seed;
} __attribute__((aligned(64)));

static struct desc d[4];

static void dma_dev(u64 did, u64 pasid)
{
    w64(DMA_M + 0, did);
    w64(DMA_M + 8, pasid);
}

/* Runs one descriptor (a copy, or a fill when src is ~0) at IOVA
 * desc_iova (the address of d[0] as the engine sees it). */
static u64 dma(u64 desc_iova, u64 src, u64 dst, u64 len, u64 ctrl)
{
    d[0].next = 0;
    d[0].ctrl = src == ~0UL ? 1 : 0;
    d[0].src = src;
    d[0].dst = dst;
    d[0].len = len;
    d[0].pat = 0x5a5a000000000000UL;
    fence();
    w64(CH0 + DESC, desc_iova);
    fence();
    w64(CH0 + CTRL, C_START | ctrl);
    u64 st = 1;
    for (int i = 0; i < 100000 && (st & 1); i++)
        st = r64(CH0 + STATUS);
    fence();
    w64(CH0 + STATUS, 6);
    return st;
}

#define D0 ((u64)&d[0])

/* APLIC source s, level high, to hart 0's M file as identity s. */
static void aplic_src(u64 s)
{
    w32(APLIC_M + 4 * s, 6);
    w32(APLIC_M + 0x3000 + 4 * s, s);
    w32(APLIC_M + 0x1edc, s);
}

static u64 wait_ei(void)
{
    u64 v = 0;
    for (int i = 0; i < 100000 && !v; i++)
        v = csrr(CSR_MTOPEI);
    csrw(CSR_MTOPEI, 0);
    return v;
}

/* ------------------------------------------------------------------ main */
int main(void)
{
    /* 1 */
    step = 1;
    CHECK(IR64(CAPS), 0x0000006850420210UL);
    CHECK(IR32(FCTL), 2);
    CHECK(IR64(DDTP), M_BARE);
    CHECK(IR64(ICVEC), 0x210);
    CHECK(IR32(IPSR), 0);
    ddt_root = alloc_pages(1, 0x1000);
    IW64(CQB, CQ_A >> 2 | 5);
    IW64(FQB, FQ_A >> 2 | 5);
    CHECK(IR64(CQB), CQ_A >> 2 | 5);
    IW32(CQT, 0);
    IW32(FQH, 0);
    IW32(CQCSR, 1);
    IW32(FQCSR, 1);
    for (int i = 0; i < 100 && (IR32(CQCSR) & 0x20000); i++)
        ;
    CHECK(IR32(CQCSR), 0x10001);
    CHECK(IR32(FQCSR), 0x10001);
    CHECK(IR32(CQH), 0);
    CHECK(IR32(FQT), 0);
    /* the IMSIC M file: identities 12 to 24, delivered; the APLIC sources */
    csrw(CSR_MISELECT, 0x70);
    csrw(CSR_MIREG, 1);
    csrw(CSR_MISELECT, 0x72);
    csrw(CSR_MIREG, 0);
    csrw(CSR_MISELECT, 0xc0);
    csrw(CSR_MIREG, 0x1ff000UL);
    aplic_src(14);
    aplic_src(15);
    aplic_src(16);
    w32(APLIC_M, 0x100);
    /* HPM: requests, IOTLB misses, DDT, first-stage, G-stage, PDT walks,
     * and IOTLB misses of PSCID 7 */
    IW64(HPMEVT(1), 1);
    IW64(HPMEVT(2), 4);
    IW64(HPMEVT(3), 5);
    IW64(HPMEVT(4), 7);
    IW64(HPMEVT(5), 8);
    IW64(HPMEVT(6), 6);
    IW64(HPMEVT(7), 4 | (7UL << 16) | (1UL << 60) | (1UL << 62));
    CHECK(IR64(HPMEVT(7)), 4 | (7UL << 16) | (1UL << 60) | (1UL << 62));
    IW64(HPMEVT(1) + 0x100, 1);  /* unimplemented counter: reads 0 */
    CHECK(IR64(HPMEVT(1) + 0x100), 0);

    /* 2: one request in flight, so a fault stops the channel at once */
    step = 2;
    w64(CH0 + 0x18, 1);
    dma_dev(5, 0);
    fill_pat(BUFP(0), 0x1000, 0xa000000000000000UL);
    CHECK(dma(D0, BUFP(0), BUFP(1), 256, 0), ST_DONE);
    check_pat(BUFP(1), 256, 0xa000000000000000UL, BUFP(0));
    CHECK(r64(CH0 + XWAIT), 0);
    no_fault();

    /* 3 */
    step = 3;
    set_mode(M_OFF);
    CHECK(dma(D0, BUFP(0), BUFP(1), 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(256, 5, 0, 0, TT_RD, D0, 0);
    set_mode(M_BARE);

    /* 4: device 5, PSCID 7: the low gigabyte of DRAM at its own address,
     * IOVA 0x4000_0000 + n * 4K at buffer page 2 + n */
    step = 4;
    u64 s1 = alloc_pages(1, 0x1000);
    map1g(s1, 0x80000000UL, 0x80000000UL, LEAF, 0);
    for (int n = 0; n < 4; n++)
        map4k(s1, 0x40000000UL + 0x1000 * n, BUFP(2 + n), LEAF, 0, 0);
    dc_set(M_1LVL, 5, TC_V, 0, 7, atp(s1, SV39), 0, 0, 0);
    fence();
    set_mode(M_1LVL);
    fill_pat(BUFP(2), 0x1000, 0xb000000000000000UL);
    zero(BUFP(3), 0x1000);
    u64 c1[8];
    for (int k = 1; k <= 7; k++)
        c1[k] = IR64(HPMCTR(k));
    CHECK(dma(D0, 0x40000040UL, 0x40001080UL, 256, 0), ST_DONE);
    check_pat(BUFP(3) + 0x80, 256, 0xb000000000000000UL, BUFP(2) + 0x40);
    CHECK(r64(BUFP(3) + 0x78), 0);
    CHECK(r64(BUFP(3) + 0x180), 0);
    u64 reqs = r64(CH0 + REQS);
    CHECK(IR64(HPMCTR(1)) - c1[1], 1 + 2 * reqs);
    CHECK(IR64(HPMCTR(2)) - c1[2], 3);
    CHECK(IR64(HPMCTR(3)) - c1[3], 1);
    CHECK(IR64(HPMCTR(4)) - c1[4], 3);
    CHECK(IR64(HPMCTR(5)) - c1[5], 0);
    CHECK(IR64(HPMCTR(6)) - c1[6], 0);
    CHECK(IR64(HPMCTR(7)) - c1[7], 3);
    if (r64(CH0 + XWAIT) == 0)
        fail(__LINE__, 0, 1);
    no_fault();
    /* device 0x45 needs DDI[1]: not in 1LVL */
    dma_dev(0x45, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(260, 0x45, 0, 0, TT_RD, D0, 0);

    /* 5 */
    step = 5;
    dma_dev(5, 0);
    for (int k = 1; k <= 7; k++)
        c1[k] = IR64(HPMCTR(k));
    CHECK(dma(D0, 0x40000040UL, 0x40001080UL, 256, 0), ST_DONE);
    CHECK(IR64(HPMCTR(2)) - c1[2], 0);
    CHECK(IR64(HPMCTR(3)) - c1[3], 0);
    CHECK(IR64(HPMCTR(4)) - c1[4], 0);
    if (IR64(HPMCTR(1)) == c1[1])
        fail(__LINE__, 0, 1);
    /* a 64 KiB NAPOT page and a 2 MiB page; a NAPOT PTE with a bad PPN
     * and a misaligned 2 MiB page fault */
    for (int n = 0; n < 16; n++)
        map4k(s1, 0x40010000UL + 0x1000 * n, BUFP(32) | 0x8000, LEAF | PTE_N, 0, 0);
    map4k(s1, 0x40020000UL, BUFP(32) | 0x4000, LEAF | PTE_N, 0, 0);
    w64(slot(s1, 0x40200000UL, 1, 0, 0), pte_of(BUF, LEAF));
    w64(slot(s1, 0x40400000UL, 1, 0, 0), pte_of(BUF + 0x1000, LEAF));
    fill_pat(BUFP(37), 0x1000, 0x7000000000000000UL);
    fill_pat(BUFP(5), 0x1000, 0x8000000000000000UL);
    fence();
    CHECK(dma(D0, 0x40015040UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x7000000000000000UL, BUFP(37) + 0x40);
    CHECK(dma(D0, 0x40205000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x8000000000000000UL, BUFP(5));
    CHECK(dma(D0, 0x40020000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(13, 5, 0, 0, TT_RD, 0x40020000UL, 0);
    CHECK(dma(D0, 0x40400000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(13, 5, 0, 0, TT_RD, 0x40400000UL, 0);

    /* 6 */
    step = 6;
    /* A clear: a read page fault */
    map4k(s1, 0x40002000UL, BUFP(4), PTE_V | PTE_R | PTE_W | PTE_U | PTE_D, 0, 0);
    /* read-only: a write page fault */
    map4k(s1, 0x40003000UL, BUFP(5), LEAF_RO, 0, 0);
    /* invalid */
    map4k(s1, 0x40004000UL, BUFP(6), 0, 0, 0);
    fence();
    CHECK(dma(D0, 0x40002010UL, 0x40001010UL, 48, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(13, 5, 0, 0, TT_RD, 0x40002010UL, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40003020UL, 32, 0), ST_ERR(SLVERR, W_WR));
    fault_expect(15, 5, 0, 0, TT_WR, 0x40003020UL, 0);
    CHECK(dma(D0, 0x40004000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(13, 5, 0, 0, TT_RD, 0x40004000UL, 0);
    /* a valid read-only page still reads */
    CHECK(dma(D0, 0x40003000UL, 0x40001000UL, 64, 0), ST_DONE);
    /* invalid DC */
    dma_dev(6, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(258, 6, 0, 0, TT_RD, D0, 0);
    /* misconfigured DC: EN_ATS without ATS */
    dc_set(M_1LVL, 7, TC_V | TC_ATS, 0, 7, atp(s1, SV39), 0, 0, 0);
    dc_set(M_1LVL, 8, TC_V | TC_DTF, 0, 8, atp(s1, SV39), 0, 0, 0);
    dc_set(M_1LVL, 9, TC_V, 0, 9, atp(s1, SV39), 0, 0, 0);
    fence();
    dma_dev(7, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(259, 7, 0, 0, TT_RD, D0, 0);
    /* DTF: no record */
    dma_dev(8, 0);
    CHECK(dma(D0, 0x40004000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_RD));
    no_fault();
    /* a PASID without PDTV */
    dma_dev(9, 0x100 | 3);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(260, 9, 1, 3, TT_RD, D0, 0);

    /* 7 */
    step = 7;
    dma_dev(5, 0);
    map4k(s1, 0x40002000UL, BUFP(4), LEAF, 0, 0);
    fill_pat(BUFP(4), 0x1000, 0xc000000000000000UL);
    fill_pat(BUFP(6), 0x1000, 0xd000000000000000UL);
    fence();
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40002000UL >> 12) << 10);
    iofence();
    CHECK(dma(D0, 0x40002000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0xc000000000000000UL, BUFP(4));
    map4k(s1, 0x40002000UL, BUFP(6), LEAF, 0, 0);
    fence();
    CHECK(dma(D0, 0x40002000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0xc000000000000000UL, BUFP(4));
    /* other PSCIDs and pages leave it */
    cmd(IOTINVAL_VMA(1, 1, 8, 0, 0), (0x40002000UL >> 12) << 10);
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40005000UL >> 12) << 10);
    cmd(IOTINVAL_VMA(0, 0, 0, 1, 3), 0);
    iofence();
    CHECK(dma(D0, 0x40002000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0xc000000000000000UL, BUFP(4));
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40002000UL >> 12) << 10);
    iofence();
    CHECK(dma(D0, 0x40002000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0xd000000000000000UL, BUFP(6));

    /* 8: 2LVL, device 0x85, GSCID 3. G stage: GPA [0, 1G) at SPA
     * 0x8000_0000 (1 GiB), GPA 0x4000_0000 + n * 4K at buffer page 8 + n.
     * First stage (tables at GPAs): IOVA 0x8000_0000 at GPA 0 (1 GiB),
     * IOVA 0x5000_0000 + n * 4K at GPA 0x4000_0000 + n * 4K. */
    step = 8;
    set_mode(M_BARE);
    set_mode(M_2LVL);
    u64 g1 = alloc_pages(4, 0x4000);
    map1g(g1, 0, 0x80000000UL, LEAF, 1);
    for (int n = 0; n < 4; n++)
        map4k(g1, 0x40000000UL + 0x1000 * n, BUFP(8 + n), LEAF, 1, 0);
    map4k(g1, 0x40002000UL, BUFP(10), LEAF_RO, 1, 0);
    u64 s2 = alloc_pages(1, 0x1000);
    map1g(s2, 0x80000000UL, 0, LEAF, 0);
    for (int n = 0; n < 4; n++)
        map4k(s2, 0x50000000UL + 0x1000 * n, 0x40000000UL + 0x1000 * n, LEAF, 0, GOFF);
    /* a first-stage table at GPA 0x7000_0000, which the G stage lacks */
    w64(slot(s2, 0x60000000UL, 1, 0, GOFF), pte_of(0x70000000UL, PTE_V));
    dc_set(M_2LVL, 0x85, TC_V, gatp(g1, 3), 11, atp(s2 - GOFF, SV39), 0, 0, 0);
    fence();
    dma_dev(0x85, 0);
    fill_pat(BUFP(8), 0x1000, 0xe000000000000000UL);
    zero(BUFP(9), 0x1000);
    for (int k = 1; k <= 7; k++)
        c1[k] = IR64(HPMCTR(k));
    CHECK(dma(D0, 0x50000100UL, 0x50001200UL, 512, 0), ST_DONE);
    check_pat(BUFP(9) + 0x200, 512, 0xe000000000000000UL, BUFP(8) + 0x100);
    CHECK(r64(BUFP(9) + 0x1f8), 0);
    CHECK(r64(BUFP(9) + 0x400), 0);
    CHECK(IR64(HPMCTR(2)) - c1[2], 3);
    CHECK(IR64(HPMCTR(3)) - c1[3], 1);
    CHECK(IR64(HPMCTR(4)) - c1[4], 3);
    /* G-stage walks: the descriptor's gigabyte page (it also translates
     * the first-stage tables and the descriptor from the G-stage TLB) and
     * the two 4 KiB pages */
    CHECK(IR64(HPMCTR(5)) - c1[5], 3);
    CHECK(IR64(HPMCTR(7)) - c1[7], 0);
    no_fault();

    /* 9 */
    step = 9;
    CHECK(dma(D0, 0x50000000UL, 0x50002018UL, 16, 0), ST_ERR(SLVERR, W_WR));
    fault_expect(23, 0x85, 0, 0, TT_WR, 0x50002018UL, 0x40002018UL);
    CHECK(dma(D0, 0x60000008UL, 0x50001000UL, 16, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(21, 0x85, 0, 0, TT_RD, 0x60000008UL, 0x70000001UL);

    /* 10: device 0x86, PD8 without a G stage. PC 3: PSCID 9 on s3 (IOVA
     * 0x4000_0000 at page 12); PC 4 invalid. */
    step = 10;
    u64 pdt = alloc_pages(1, 0x1000);
    u64 s3 = alloc_pages(1, 0x1000);
    map1g(s3, 0x80000000UL, 0x80000000UL, LEAF, 0);
    map4k(s3, 0x40000000UL, BUFP(12), LEAF, 0, 0);
    map4k(s3, 0x40001000UL, BUFP(13), LEAF, 0, 0);
    u64 s4 = alloc_pages(1, 0x1000);
    map1g(s4, 0x80000000UL, 0x80000000UL, LEAF, 0);
    map4k(s4, 0x40000000UL, BUFP(14), LEAF, 0, 0);
    map4k(s4, 0x40001000UL, BUFP(13), LEAF, 0, 0);
    w64(pdt + 3 * 16 + 8, atp(s3, SV39));
    w64(pdt + 3 * 16, (9UL << 12) | 1);
    dc_set(M_2LVL, 0x86, TC_V | TC_PDTV, 0, 0, atp(pdt, PD8), 0, 0, 0);
    fill_pat(BUFP(12), 0x1000, 0x1000000000000000UL);
    fill_pat(BUFP(14), 0x1000, 0x2000000000000000UL);
    fill_pat(BUFP(15), 0x1000, 0x3000000000000000UL);
    fence();
    dma_dev(0x86, 0x100 | 3);
    for (int k = 1; k <= 7; k++)
        c1[k] = IR64(HPMCTR(k));
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 128, 0), ST_DONE);
    check_pat(BUFP(13), 128, 0x1000000000000000UL, BUFP(12));
    CHECK(IR64(HPMCTR(6)) - c1[6], 1);
    dma_dev(0x86, 0x100 | 4);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_DESC));
    fault_expect(266, 0x86, 1, 4, TT_RD, D0, 0);
    /* no PASID, DPE clear: the first stage is Bare */
    dma_dev(0x86, 0);
    CHECK(dma(D0, BUFP(15), BUFP(13), 64, 0), ST_DONE);
    check_pat(BUFP(13), 64, 0x3000000000000000UL, BUFP(15));
    /* PC 3 moves to PSCID 10 on s4: seen only after IODIR.INVAL_PDT */
    w64(pdt + 3 * 16 + 8, atp(s4, SV39));
    w64(pdt + 3 * 16, (10UL << 12) | 1);
    fence();
    dma_dev(0x86, 0x100 | 3);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(13), 64, 0x1000000000000000UL, BUFP(12));
    cmd(IODIR_PDT(0x86, 3), 0);
    iofence();
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(13), 64, 0x2000000000000000UL, BUFP(14));
    /* device 0x85 moves to PSCID 12 on s5 (IOVA 0x5000_0000 at GPA
     * 0x4000_3000): seen only after IODIR.INVAL_DDT */
    u64 s5 = alloc_pages(1, 0x1000);
    map1g(s5, 0x80000000UL, 0, LEAF, 0);
    map4k(s5, 0x50000000UL, 0x40003000UL, LEAF, 0, GOFF);
    map4k(s5, 0x50001000UL, 0x40001000UL, LEAF, 0, GOFF);
    dc_set(M_2LVL, 0x85, TC_V, gatp(g1, 3), 12, atp(s5 - GOFF, SV39), 0, 0, 0);
    fill_pat(BUFP(11), 0x1000, 0x4000000000000000UL);
    fence();
    dma_dev(0x85, 0);
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0xe000000000000000UL, BUFP(8));
    cmd(IODIR_DDT(1, 0x85), 0);
    iofence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0x4000000000000000UL, BUFP(11));
    /* the G stage moves GPA 0x4000_3000 to page 16: after IOTINVAL.GVMA */
    map4k(g1, 0x40003000UL, BUFP(16), LEAF, 1, 0);
    fill_pat(BUFP(16), 0x1000, 0x5000000000000000UL);
    fence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0x4000000000000000UL, BUFP(11));
    cmd(IOTINVAL_GVMA(1, 4), 0);
    iofence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0x4000000000000000UL, BUFP(11));
    cmd(IOTINVAL_GVMA(1, 3), 0);
    iofence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0x5000000000000000UL, BUFP(16));

    /* 11 */
    step = 11;
    w64(FLAG + 8, 0);
    fence();
    cmd(IOFENCE(1, 0, 0xfeed), (FLAG + 12) >> 2);
    CHECK(r64(FLAG + 8), 0xfeedUL << 32);
    IW32(CQCSR, 3);
    cmd(IOFENCE(0, 1, 0), 0);
    CHECK(IR32(CQCSR), 0x10803);
    CHECK(IR32(IPSR), 1);
    CHECK(wait_ei(), (14UL << 16) | 14);
    IW32(CQCSR, 0x803);
    IW32(IPSR, 1);
    CHECK(IR32(IPSR), 0);
    CHECK(IR32(CQCSR), 0x10003);

    /* 12: device 0x87, G stage only, GSCID 4; MSIs to the guest pages
     * 0x5000_0000 and 0x5000_1000: MSI PTE 0 to hart 0's M file, 1
     * invalid. The descriptor is at its GPA. */
    step = 12;
    u64 mpt = alloc_pages(1, 0x1000);
    w64(mpt, pte_of(0x24000000UL, 1 | (3 << 1)));
    dc_set(M_2LVL, 0x87, TC_V, gatp(g1, 4), 0, 0, atp(mpt, FLAT), 1, 0x50000);
    fence();
    dma_dev(0x87, 0);
    w64(CH0 + MSIADDR, 0x50000000UL);
    w64(CH0 + MSIDATA, 20);
    irq_seen = 0;
    csrs(0x304, 1UL << 11);
    csrs(0x300, 1UL << 3);
    CHECK(dma(D0 - GOFF, ~0UL, BUFP(17) - GOFF, 64, C_MSIE), ST_DONE);
    for (int i = 0; i < 10000 && !irq_seen; i++)
        ;
    CHECK(irq_seen, (20UL << 16) | 20);
    for (u64 i = 0; i < 64; i += 8)
        CHECK(r64(BUFP(17) + i), 0x5a5a000000000000UL);
    __asm__ volatile("csrc mstatus, %0" ::"r"(8UL));
    w64(CH0 + MSIADDR, 0x50001000UL);
    CHECK(dma(D0 - GOFF, ~0UL, BUFP(17) - GOFF, 64, C_MSIE), ST_ERR(SLVERR, W_MSI));
    fault_expect(262, 0x87, 0, 0, TT_WR, 0x50001000UL, 0);

    /* 13 */
    step = 13;
    dma_dev(5, 0);
    set_mode(M_1LVL);
    IW32(COUNTINH, 2);
    IW64(HPMCTR(1), ~0UL);
    IW64(HPMEVT(1), 1);
    CHECK(IR32(COUNTOVF) & 2, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_DONE);
    CHECK(IR64(HPMCTR(1)), ~0UL);
    IW32(COUNTINH, 0);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_DONE);
    CHECK(IR32(COUNTOVF) & 2, 2);
    CHECK(IR64(HPMEVT(1)) >> 63, 1);
    CHECK(IR32(IPSR), 4);
    CHECK(wait_ei(), (16UL << 16) | 16);
    IW32(IPSR, 4);
    u64 cy = IR64(HPMCYC);
    if (IR64(HPMCYC) <= cy)
        fail(__LINE__, cy, 0);
    IW32(COUNTINH, 1);
    cy = IR64(HPMCYC);
    CHECK(IR64(HPMCYC), cy);
    IW32(COUNTINH, 0);

    /* 14 */
    step = 14;
    IW32(FQCSR, 3);
    CHECK(dma(D0, 0x40004000UL, 0x40001000UL, 64, 0), ST_ERR(SLVERR, W_RD));
    fault_expect(13, 5, 0, 0, TT_RD, 0x40004000UL, 0);
    CHECK(IR32(IPSR), 2);
    CHECK(wait_ei(), (15UL << 16) | 15);
    IW32(IPSR, 2);
    CHECK(IR32(IPSR), 0);

    /* 15: device 5, PSCID 7: IOVA 0x4060_0000 + n * 4K at pages 40 + n
     * through level-0 table l0a, or at pages 44 + n through l0b */
    step = 15;
    inval_all();
    u64 l0a = alloc_pages(1, 0x1000), l0b = alloc_pages(1, 0x1000);
    for (int n = 0; n < 4; n++) {
        w64(l0a + 8 * n, pte_of(BUFP(40 + n), LEAF));
        w64(l0b + 8 * n, pte_of(BUFP(44 + n), LEAF));
        fill_pat(BUFP(40 + n), 64, 0x0100000000000000UL);
        fill_pat(BUFP(44 + n), 64, 0x0200000000000000UL);
    }
    u64 l1e = slot(s1, 0x40600000UL, 1, 0, 0);
    w64(l1e, pte_of(l0a, PTE_V));
    fence();
    CHECK(dma(D0, 0x40600000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(40));
    w64(l1e, pte_of(l0b, PTE_V));
    fence();
    CHECK(dma(D0, 0x40601000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(41));
    cmd(IOTINVAL_VMA(0, 1, 8, 0, 0), 0);
    iofence();
    CHECK(dma(D0, 0x40602000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(42));
    cmd(IOTINVAL_VMA(0, 1, 7, 0, 0), 0);
    iofence();
    CHECK(dma(D0, 0x40603000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0200000000000000UL, BUFP(47));
    w64(l1e, pte_of(l0a, PTE_V));
    fence();
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40603000UL >> 12) << 10);
    iofence();
    CHECK(dma(D0, 0x40602000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(42));
    /* a 2 MiB page moved: IOTINVAL.VMA of another 4 KiB page in it */
    CHECK(dma(D0, 0x40205000UL, 0x40001000UL, 64, 0), ST_DONE);
    for (u64 i = 0; i < 64; i += 8)
        CHECK(r64(BUFP(3) + i), r64(BUF + 0x5000 + i));
    w64(slot(s1, 0x40200000UL, 1, 0, 0), pte_of(0x80000000UL, LEAF));
    fence();
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40207000UL >> 12) << 10);
    iofence();
    CHECK(dma(D0, 0x40205000UL, 0x40001000UL, 64, 0), ST_DONE);
    for (u64 i = 0; i < 64; i += 8)
        CHECK(r64(BUFP(3) + i), r64(0x80005000UL + i));
    /* a miss prefetches the next page's translation, which IOTINVAL.VMA
     * of that page drops */
    inval_all();
    CHECK(dma(D0, 0x40600000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(40));
    w64(l0a + 8, pte_of(BUFP(45), LEAF));
    fence();
    CHECK(dma(D0, 0x40601000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0100000000000000UL, BUFP(41));
    cmd(IOTINVAL_VMA(1, 1, 7, 0, 0), (0x40601000UL >> 12) << 10);
    iofence();
    CHECK(dma(D0, 0x40601000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x0200000000000000UL, BUFP(45));
    /* device 0x85 (GSCID 3): IOVA 0x5000_0000 at GPA 0x4000_3000, which
     * the G stage maps through level-0 table g0b at page 23 instead */
    set_mode(M_BARE);
    set_mode(M_2LVL);
    dma_dev(0x85, 0);
    u64 g0b = alloc_pages(1, 0x1000);
    for (int n = 0; n < 4; n++)
        w64(g0b + 8 * n, pte_of(BUFP(20 + n), LEAF));
    fill_pat(BUFP(23), 64, 0x0300000000000000UL);
    u64 g1e = slot(g1, 0x40000000UL, 1, 1, 0);
    u64 g1old = r64(g1e);
    fence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(9), 64, 0x5000000000000000UL, BUFP(16));
    w64(g1e, pte_of(g0b, PTE_V));
    fence();
    cmd(IOTINVAL_GVMA(1, 3), 0);
    iofence();
    CHECK(dma(D0, 0x50000000UL, 0x50001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(21), 64, 0x0300000000000000UL, BUFP(23));
    w64(g1e, g1old);
    fence();
    cmd(IOTINVAL_GVMA(1, 3), 0);
    iofence();
    dma_dev(5, 0);
    no_fault();

    /* 16 */
    step = 16;
    set_mode(M_BARE);
    set_mode(M_3LVL);
    dc_set(M_3LVL, 0x99, TC_V, 0, 7, atp(s1, SV39), 0, 0, 0);
    fence();
    inval_all();
    dma_dev(0x99, 0);
    fill_pat(BUFP(2), 0x1000, 0x6000000000000000UL);
    CHECK(dma(D0, 0x40000000UL, 0x40001000UL, 64, 0), ST_DONE);
    check_pat(BUFP(3), 64, 0x6000000000000000UL, BUFP(2));
    no_fault();
    w64(CQ_A + 16 * cq_tail, 0x7f);
    w64(CQ_A + 16 * cq_tail + 8, 0);
    fence();
    IW32(CQT, (cq_tail + 1) & 63);
    for (int i = 0; i < 1000 && !(IR32(CQCSR) & 0x400); i++)
        ;
    CHECK(IR32(CQCSR), 0x10403);
    CHECK(IR32(CQH), cq_tail);
    CHECK(wait_ei(), (14UL << 16) | 14);

    tohost = 1;
    for (;;)
        ;
}
