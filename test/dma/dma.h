/* The DMA engine's registers and descriptors (see src/peripheral/dma_engine.veryl). */

#define DMA_S    0x10010000
#define DMA_M    0x10011000
#define CH0      DMA_S
#define CH1      (DMA_S + 0x100)

#define CTRL     0x00
#define STATUS   0x08
#define DESC     0x10
#define MAXOUT   0x18
#define MSIADDR  0x20
#define MSIDATA  0x28
#define ERRADDR  0x30
#define BYTES    0x40
#define CYCLES   0x48
#define REQS     0x50
#define LATSUM   0x58
#define LATMAX   0x60
#define XWAIT    0x68

#define DEVID    0x00
#define PASID    0x08

#define C_START  1
#define C_IE     2
#define C_MSIE   4

#define ST_DONE  2
#define ST_ERR(resp, where) (4 | ((resp) << 4) | ((where) << 8))

#define OP_COPY   0
#define OP_FILL   1
#define OP_STRIDE 2
#define OP_RANDOM 3
#define CTL(op, dir, elog, win, count) \
    ((op) | ((dir) << 4) | ((elog) << 8) | ((win) << 16) | ((count) << 32))

#define DESCR(next, ctrl, src, dst, len, stride, pat, seed) \
    .balign 64;                                            \
    .dword next, ctrl, src, dst, len, stride, pat, seed

#define TOHOST   0x80003000

#define CSR_MISELECT 0x350
#define CSR_MIREG    0x351
#define CSR_MTOPEI   0x35c

#define APLIC_M     0x0C000000
#define SOURCECFG(i) (4 * (i))
#define SETIENUM    0x1EDC
#define TARGET(i)   (0x3000 + 4 * (i))
#define DMA_SRC     12

#define CHECK(reg, val) \
    li   t2, val;       \
    bne  reg, t2, fail
