/* IOMMU bandwidth and latency on hart 0, with DMA channel 0 as the
 * requester. Each mode runs three cases from a cold IOTLB:
 *   S  a sequential copy of 256 KiB (MAXOUT 4)
 *   R  512 random line reads in a 4 MiB window (MAXOUT 4)
 *   L  256 random line reads in the same window (MAXOUT 1)
 * Modes: B Bare; 1 first stage (Sv39) on 4 KiB pages; 2 the same on
 * 2 MiB pages; 3 two stages (Sv39 over Sv39x4), 4 KiB pages in both; 4
 * two stages, 2 MiB pages in both. A translated IOVA is SPA - 0x4000_0000
 * (and the GPA equals the IOVA). With -DNO_IOMMU only Bare runs, without
 * touching the IOMMU.
 *
 * Each case prints one UART line of decimal fields:
 *   <mode><case> b= c= r= s= m= x= h1= ... h7=
 * BYTES, CYCLES, REQS, LATSUM, LATMAX and XWAIT of the channel and the
 * deltas of iohpmctr1-7 (requests, IOTLB misses, DDT walks, first-stage
 * walks, G-stage walks and the custom cycle events 16384 and 16386).
 *
 * A failed check prints the line, the value and the expected value and
 * writes tohost = (step << 8) | 0xF0; a trap (mcause << 8) | 0xE0.
 */
#include <stdint.h>

typedef uint64_t u64;
typedef uint32_t u32;

#define IOMMU 0x03010000UL
#define DMA_S 0x10010000UL
#define DMA_M 0x10011000UL
#define UART  0x10000000UL

#define DDTP     0x10
#define CQB      0x18
#define CQH      0x20
#define CQT      0x24
#define FQB      0x28
#define FQH      0x30
#define FQT      0x34
#define CQCSR    0x48
#define FQCSR    0x4c
#define HPMCTR(n) (0x68 + 8 * ((n) - 1))
#define HPMEVT(n) (0x160 + 8 * ((n) - 1))

#define M_BARE 1
#define M_1LVL 2

#define CH0     DMA_S
#define CTRL    0x00
#define STATUS  0x08
#define DESC    0x10
#define MAXOUT  0x18
#define BYTES   0x40
#define CYCLES  0x48
#define REQS    0x50
#define LATSUM  0x58
#define LATMAX  0x60
#define XWAIT   0x68
#define ST_DONE 2

#define PTE_V 0x01
#define LEAF  (0x01 | 0x02 | 0x04 | 0x10 | 0x40 | 0x80)
#define SV39  (8UL << 60)

#define CQ_A   0x800f0000UL
#define FQ_A   0x800f1000UL
#define FLAG   0x800f2000UL
#define TABLES 0x80100000UL
#define MAP_LO 0x80000000UL
#define MAP_N  0x00c00000UL
#define SRC    0x80400000UL
#define DST    0x80600000UL
#define WIN    0x80800000UL
#define SEQ_N  0x40000UL
#define IOFF   0x40000000UL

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

static void putc_(int c) { *(volatile uint8_t *)UART = c; }

static void puthex(u64 v)
{
    for (int s = 60; s >= 0; s -= 4) {
        int d = (v >> s) & 15;
        putc_(d < 10 ? '0' + d : 'a' + d - 10);
    }
    putc_('\n');
}

static void putdec(u64 v)
{
    char b[24];
    int n = 0;
    do {
        b[n++] = '0' + v % 10;
        v /= 10;
    } while (v);
    while (n)
        putc_(b[--n]);
}

static void field(const char *k, u64 v)
{
    putc_(' ');
    while (*k)
        putc_(*k++);
    putc_('=');
    putdec(v);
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

/* ---------------------------------------------------------------- tables */
static u64 pool = TABLES;

static u64 alloc_pages(u64 n, u64 align)
{
    pool = (pool + align - 1) & ~(align - 1);
    u64 p = pool;
    pool += n * 0x1000;
    for (u64 i = 0; i < n * 0x1000; i += 8)
        w64(p + i, 0);
    return p;
}

static u64 pte_of(u64 pa, u64 flags) { return ((pa >> 12) << 10) | flags; }

/* The PTE slot for va at level lvl of the table at root (an SPA);
 * next-level pointers hold SPA - toff. x4 is the Sv39x4 root. */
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

/* Maps [va, va + n) at pa with pages of level lvl (0 or 1). */
static void map_range(u64 root, u64 va, u64 pa, u64 n, int lvl, int x4, u64 toff)
{
    u64 pg = 1UL << (12 + 9 * lvl);
    for (u64 o = 0; o < n; o += 0x200000) {
        u64 s = slot(root, va + o, lvl, x4, toff);
        if (lvl)
            w64(s, pte_of(pa + o, LEAF));
        else
            for (u64 i = 0; i < 0x200000; i += pg)
                w64(s + (i >> 12) * 8, pte_of(pa + o + i, LEAF));
    }
}

static u64 ddt_root;

static void dc_set(u64 did, u64 gat, u64 pscid, u64 fsc)
{
    u64 a = ddt_root + did * 64;
    w64(a + 8, gat);
    w64(a + 16, pscid << 12);
    w64(a + 24, fsc);
    for (int i = 32; i < 64; i += 8)
        w64(a + i, 0);
    w64(a, 1);
}

/* ---------------------------------------------------------------- queues */
static u32 cq_tail;

static void cmd(u64 d0, u64 d1)
{
    w64(CQ_A + 16 * cq_tail, d0);
    w64(CQ_A + 16 * cq_tail + 8, d1);
    cq_tail = (cq_tail + 1) & 63;
    fence();
    IW32(CQT, cq_tail);
    for (int i = 0; i < 20000 && IR32(CQH) != cq_tail; i++)
        ;
    CHECK(IR32(CQCSR) & 0x700, 0);
    CHECK(IR32(CQH), cq_tail);
    fence();
}

/* Drops every cached translation and context. */
static void inval_all(void)
{
    cmd(1UL, 0);
    cmd(1UL | (1UL << 7), 0);
    cmd(3UL, 0);
    w64(FLAG, 0);
    fence();
    cmd(2UL | (1UL << 10) | (3UL << 12) | (0x600dUL << 32), FLAG >> 2);
    CHECK(r32(FLAG), 0x600d);
}

/* ------------------------------------------------------------------- DMA */
struct desc {
    u64 next, ctrl, src, dst, len, stride, pat, seed;
} __attribute__((aligned(64)));

static struct desc d;

#define CTL(op, win, count) ((u64)(op) | ((u64)(win) << 16) | ((u64)(count) << 32))

/* Runs d (at IOVA dva) with maxout requests in flight. */
static void dma_run(u64 dva, u64 maxout)
{
    fence();
    w64(CH0 + MAXOUT, maxout);
    w64(CH0 + DESC, dva);
    fence();
    w64(CH0 + CTRL, 1);
    u64 st = 1;
    for (int i = 0; i < 2000000 && (st & 1); i++)
        st = r64(CH0 + STATUS);
    fence();
    w64(CH0 + STATUS, 6);
    CHECK(st, ST_DONE);
}

static void dma_desc(u64 ctrl, u64 src, u64 dst, u64 len, u64 seed)
{
    d.next = 0;
    d.ctrl = ctrl;
    d.src = src;
    d.dst = dst;
    d.len = len;
    d.stride = 0;
    d.pat = 0;
    d.seed = seed;
}

static int iommu_on = 1;

static void measure(int mode, int cs, u64 dva, u64 maxout)
{
    u64 h[8];
    if (iommu_on) {
        inval_all();
        for (int k = 1; k <= 7; k++)
            h[k] = IR64(HPMCTR(k));
    }
    dma_run(dva, maxout);
    putc_(mode);
    putc_(cs);
    field("b", r64(CH0 + BYTES));
    field("c", r64(CH0 + CYCLES));
    field("r", r64(CH0 + REQS));
    field("s", r64(CH0 + LATSUM));
    field("m", r64(CH0 + LATMAX));
    field("x", r64(CH0 + XWAIT));
    if (iommu_on) {
        static const char *hn[8] = {"", "h1", "h2", "h3", "h4", "h5", "h6", "h7"};
        for (int k = 1; k <= 7; k++)
            field(hn[k], IR64(HPMCTR(k)) - h[k]);
    }
    putc_('\n');
}

/* The cases of one mode; off is the IOVA offset (0 in Bare). */
static void cases(int mode, u64 off)
{
    u64 dva = (u64)&d - off;
    /* clear the copy's destination (not measured), then copy */
    dma_desc(CTL(1, 0, 0), 0, DST - off, SEQ_N, 0);
    dma_run(dva, 4);
    dma_desc(CTL(0, 0, 0), SRC - off, DST - off, SEQ_N, 0);
    measure(mode, 'S', dva, 4);
    for (u64 i = 0; i < SEQ_N; i += 64)
        CHECK(r64(DST + i), 0x5a00000000000000UL | i);
    dma_desc(CTL(3, 16, 512), WIN - off, 0, 0, 0x2545);
    measure(mode, 'R', dva, 4);
    dma_desc(CTL(3, 16, 256), WIN - off, 0, 0, 0x9e37);
    measure(mode, 'L', dva, 1);
}

/* ------------------------------------------------------------------ main */
int main(void)
{
    step = 1;
    for (u64 i = 0; i < SEQ_N; i += 8)
        w64(SRC + i, 0x5a00000000000000UL | i);
    fence();
#ifdef NO_IOMMU
    iommu_on = 0;
    cases('B', 0);
#else
    ddt_root = alloc_pages(1, 0x1000);
    IW64(CQB, CQ_A >> 2 | 5);
    IW64(FQB, FQ_A >> 2 | 5);
    IW32(CQT, 0);
    IW32(FQH, 0);
    IW32(CQCSR, 1);
    IW32(FQCSR, 1);
    for (int i = 0; i < 100 && (IR32(CQCSR) & 0x20000); i++)
        ;
    CHECK(IR32(CQCSR), 0x10001);
    IW64(HPMEVT(1), 1);
    IW64(HPMEVT(2), 4);
    IW64(HPMEVT(3), 5);
    IW64(HPMEVT(4), 7);
    IW64(HPMEVT(5), 8);
    IW64(HPMEVT(6), 16384);
    IW64(HPMEVT(7), 16386);
    CHECK(IR64(HPMEVT(7)), 16386);

    /* device 1: first stage on 4 KiB pages; 2: on 2 MiB pages; 3 and 4:
     * two stages, GSCID 3 and 4 */
    for (int lvl = 0; lvl < 2; lvl++) {
        u64 s = alloc_pages(1, 0x1000);
        map_range(s, MAP_LO - IOFF, MAP_LO, MAP_N, lvl, 0, 0);
        dc_set(1 + lvl, 0, 1 + lvl, SV39 | (s >> 12));
        u64 g = alloc_pages(4, 0x4000);
        map_range(g, MAP_LO - IOFF, MAP_LO, MAP_N, lvl, 1, 0);
        u64 s2 = alloc_pages(1, 0x1000);
        map_range(s2, MAP_LO - IOFF, MAP_LO - IOFF, MAP_N, lvl, 0, IOFF);
        dc_set(3 + lvl, SV39 | ((3UL + lvl) << 44) | (g >> 12), 3 + lvl, SV39 | ((s2 - IOFF) >> 12));
    }
    fence();

    step = 2;
    cases('B', 0);
    IW64(DDTP, (ddt_root >> 2) | M_1LVL);
    for (int m = 1; m <= 4; m++) {
        step = 2 + m;
        w64(DMA_M, m);
        cases('0' + m, IOFF);
    }
    CHECK(IR32(FQT), 0);
#endif
    tohost = 1;
    for (;;)
        ;
}
