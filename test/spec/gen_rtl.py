#!/usr/bin/env python3
"""Make the RTL runs of SPEC checkpoints: one #[test] module on
spec_soc_harness per checkpoint, written to tb/test_spec_gen.veryl
(gitignored), and the loader ELF of each next to its checkpoint.

    gen_rtl.py [--core W2] [--interval 10000000] [--only I,...] [--tag T] [--append]
               <ckpt root> [benchmark ...]
    gen_rtl.py [--core W2] --dir <checkpoint dir> --warmup W --len L

The checkpoints of a root are <root>/<benchmark>/<n>/<interval>/ (ckpt.sh):
the measured part is the first --len (default INTERVAL) instructions of the
interval-th interval, and the warmup is what the checkpoint holds before it. Run them with
    veryl test --ignored --test test_spec_
"""
import argparse
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
MAIN = os.path.dirname(os.path.abspath(subprocess.check_output(
    ["git", "-C", HERE, "rev-parse", "--git-common-dir"], text=True).strip()))
TC = f"{MAIN}/toolchain/elf/bin/riscv64-unknown-elf-"
CK = f"{HERE}/ckpt"


def icount(path):
    for line in open(path):
        k, v = line.split()[:2]
        if k == "icount":
            return int(v)
    raise ValueError(path)


def build(d):
    """The loader ELF of checkpoint dir d and tohost's PA."""
    subprocess.run([sys.executable, f"{CK}/mkimage.py", d, f"{d}/image.bin"], check=True,
                   stdout=subprocess.DEVNULL)
    elf = f"{d}/replay_rtl.elf"
    subprocess.run([TC + "gcc", "-march=rv64imac_zicsr", "-mabi=lp64", "-mcmodel=medany", "-O2",
                    "-nostdlib", "-nostartfiles", "-ffreestanding",
                    "-fno-tree-loop-distribute-patterns", "-DNO_TRIG", "-T", f"{CK}/link.ld",
                    f'-DIMAGE="{d}/image.bin"', f"{CK}/entry.S", f"{CK}/replay.c", "-o", elf],
                   check=True)
    syms = subprocess.check_output([TC + "nm", elf], text=True)
    tohost = int(re.search(r"^([0-9a-f]+) \S tohost$", syms, re.M).group(1), 16)
    return elf, tohost


MODULE = """
#[test({name})]
#[ignore]
module {name} {{
    inst clk: $tb::clock_gen;
    inst rst: $tb::reset_gen ( clk );
    var done: logic;
    var fail: logic;
    var cyc : logic<64>;
    var mreq: axi4_tb_pkg::MemReq;
    var mrd : logic<64>;
    inst dram: $comp::dram #(
        BASE: 64'h8000_0000,
        ELF : "{elf}",
    ) (
        clk          ,
        req  : mreq  ,
        rdata: mrd   ,
    );
    inst h: spec_soc_harness #(
        TOHOST_PA: 64'h{tohost:x},
        WARMUP   : 64'd{warmup},
        LEN      : 64'd{length},
        CORE     : soc_pkg::CoreSel::{core},
    ) (
        clk             ,
        rst             ,
        o_done  : done  ,
        o_fail  : fail  ,
        o_cycles: cyc   ,
        o_mreq  : mreq  ,
        i_mrdata: mrd   ,
    );
    initial {{
        rst.assert(clk);
        for _i in 0..{chunks} {{
            clk.next(100000);
            if done {{
                break;
            }}
        }}
        $display("{name}: done=%b fail=%b cycles=%d", done, fail, cyc);
        $assert(done && !fail, "{name} fail");
        $finish();
    }}
}}
"""


def module(name, d, warmup, length, core):
    elf, tohost = build(d)
    # Generous: CPI 20 over the whole checkpoint.
    chunks = (warmup + length) * 20 // 100000 + 10
    return MODULE.format(name=name, elf=elf, tohost=tohost, warmup=warmup,
                         length=length, core=core, chunks=chunks)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--core", default="W2", choices=["W2", "W4"])
    ap.add_argument("--interval", type=int, default=10000000)
    ap.add_argument("--dir")
    ap.add_argument("--warmup", type=int)
    ap.add_argument("--len", type=int)
    ap.add_argument("--only", type=lambda s: s.split(","), help="intervals to keep")
    ap.add_argument("--tag", default="", help="appended to the test names")
    ap.add_argument("--append", action="store_true")
    ap.add_argument("root", nargs="?")
    ap.add_argument("bench", nargs="*")
    a = ap.parse_args()

    mods = []
    if a.dir:
        d = os.path.abspath(a.dir)
        name = "test_spec_" + re.sub(r"\W", "_", os.path.basename(d))
        mods.append(module(name, d, a.warmup, a.len, a.core))
    else:
        root = os.path.abspath(a.root)
        benches = a.bench or sorted(b for b in os.listdir(root) if b != "log")
        for b in benches:
            for n in sorted(os.listdir(f"{root}/{b}")):
                if not os.path.isdir(f"{root}/{b}/{n}"):
                    continue
                for i in sorted(os.listdir(f"{root}/{b}/{n}"), key=int):
                    d = f"{root}/{b}/{n}/{i}"
                    if not os.path.exists(f"{d}/end.regs") or a.only and i not in a.only:
                        continue
                    warmup = int(i) * a.interval - icount(f"{d}/start.regs")
                    name = "test_spec_" + re.sub(r"\W", "_", f"{b}_{n}_{i}{a.tag}").lower()
                    mods.append(module(name, d, warmup, a.len or a.interval, a.core))
    out = f"{ROOT}/tb/test_spec_gen.veryl"
    with open(out, "a" if a.append else "w") as f:
        if not a.append:
            f.write("// Generated by test/spec/gen_rtl.py: SPEC checkpoint runs.\n")
        f.writelines(mods)
    print(f"{len(mods)} tests -> {out}")


if __name__ == "__main__":
    main()
