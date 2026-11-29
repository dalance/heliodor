#!/usr/bin/env python3
"""Pack one checkpoint of libckpt.so into the memory image that replay.c runs.

    mkimage.py <checkpoint dir> <out.bin> [--base 0x80100000]

The image is loaded at physical address BASE and holds, in order: the header
(struct image in replay.c), the start and end registers, the syscall records,
the memory those syscalls wrote (as per-page copies), the Sv39 page tables and
the captured user pages. Every user page gets its own physical page, mapped
user RWX with A and D set.
"""
import argparse
import struct
import sys

PAGE = 4096
NREG = 65  # pc, x1-x31 (slot 0 is pc), f0-f31, fcsr
MAGIC = 0x74706b6370736568  # "hespckpt"


def read_regs(path):
    regs = {}
    for line in open(path):
        k, *v = line.split()
        regs[k] = v[0] if v else None
    if "exit" in regs:
        return None
    r = [0] * NREG
    r[0] = int(regs["pc"], 16)
    for i in range(1, 32):
        r[i] = int(regs[f"x{i}"], 16)
    for i in range(32):
        r[32 + i] = int(regs[f"f{i}"], 16)
    r[64] = int(regs["fcsr"], 16)
    return r, int(regs["icount"])


def read_pages(path):
    pages = {}
    data = open(path, "rb").read()
    for off in range(0, len(data), 8 + PAGE):
        (va,) = struct.unpack_from("<Q", data, off)
        pages[va] = data[off + 8:off + 8 + PAGE]
    return pages


def read_sys(path):
    out = []
    for line in open(path):
        f = line.split()
        out.append((int(f[1]), int(f[8]), int(f[0])))
    return out


def read_sysmem(path):
    data = open(path, "rb").read()
    off = 0
    while off < len(data):
        idx, va, n = struct.unpack_from("<QQQ", data, off)
        off += 24
        yield idx, va, data[off:off + n]
        off += n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ckpt")
    ap.add_argument("out")
    ap.add_argument("--base", type=lambda s: int(s, 0), default=0x80100000)
    a = ap.parse_args()

    start, icount0 = read_regs(f"{a.ckpt}/start.regs")
    end = read_regs(f"{a.ckpt}/end.regs")
    if end is None:
        sys.exit("mkimage: the window runs into the exit, which cannot be checked")
    end, icount1 = end
    pages = read_pages(f"{a.ckpt}/pages.bin")
    syscalls = read_sys(f"{a.ckpt}/sys.txt")
    for va in pages:
        if va >> 38:
            sys.exit(f"mkimage: page {va:#x} is outside the Sv39 user half")

    vas = sorted(pages)
    l1 = sorted({va >> 30 for va in vas})
    l0 = sorted({va >> 21 for va in vas})

    # Copies are split at page boundaries, since the user pages are not
    # contiguous in physical memory.
    copies = []
    for idx, va, data in read_sysmem(f"{a.ckpt}/sysmem.bin"):
        pos = 0
        while pos < len(data):
            v = va + pos
            n = min(len(data) - pos, PAGE - (v & (PAGE - 1)))
            copies.append((idx, v, data[pos:pos + n]))
            pos += n

    hdr_size = 16 * 8
    regs_at = a.base + hdr_size
    end_at = regs_at + NREG * 8
    sys_at = end_at + NREG * 8
    copy_at = sys_at + len(syscalls) * 3 * 8
    data_at = copy_at + len(copies) * 4 * 8
    pos = data_at
    copy_src = []
    for _, _, d in copies:
        copy_src.append(pos)
        pos += (len(d) + 7) & ~7
    pt_at = (pos + PAGE - 1) & ~(PAGE - 1)
    root = pt_at
    l1_pa = {k: pt_at + PAGE * (1 + i) for i, k in enumerate(l1)}
    l0_pa = {k: pt_at + PAGE * (1 + len(l1) + i) for i, k in enumerate(l0)}
    user_at = pt_at + PAGE * (1 + len(l1) + len(l0))
    page_pa = {va: user_at + PAGE * i for i, va in enumerate(vas)}
    total = user_at + PAGE * len(vas) - a.base

    img = bytearray(total)

    def put(pa, fmt, *v):
        struct.pack_into(fmt, img, pa - a.base, *v)

    for k, pa in l1_pa.items():
        put(root + 8 * (k & 511), "<Q", (pa >> 12) << 10 | 1)
    for k, pa in l0_pa.items():
        put(l1_pa[k >> 9] + 8 * (k & 511), "<Q", (pa >> 12) << 10 | 1)
    for va, pa in page_pa.items():
        put(l0_pa[va >> 21] + 8 * ((va >> 12) & 511), "<Q", (pa >> 12) << 10 | 0xdf)
        img[pa - a.base:pa - a.base + PAGE] = pages[va]

    put(regs_at, f"<{NREG}Q", *start)
    put(end_at, f"<{NREG}Q", *end)
    for i, (nr, ret, rel) in enumerate(syscalls):
        put(sys_at + 24 * i, "<QqQ", nr, ret, rel)
    for i, (idx, va, d) in enumerate(copies):
        pg = va & ~(PAGE - 1)
        if pg not in page_pa:
            sys.exit(f"mkimage: syscall {idx} writes {va:#x}, a page the window never captured")
        put(copy_at + 32 * i, "<QQQQ", idx, copy_src[i], page_pa[pg] + (va - pg), len(d))
        img[copy_src[i] - a.base:copy_src[i] - a.base + len(d)] = d

    satp = 8 << 60 | root >> 12
    put(a.base, "<9Q", MAGIC, satp, icount1 - icount0, len(syscalls), sys_at,
        len(copies), copy_at, regs_at, end_at)
    open(a.out, "wb").write(img)
    print(f"{len(vas)} pages, {len(syscalls)} syscalls, {len(copies)} copies, "
          f"{icount1 - icount0} instructions, {total} bytes")


if __name__ == "__main__":
    main()
