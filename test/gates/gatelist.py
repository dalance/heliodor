"""Gate list parser shared by gen_core_tests.py and test/golden/run_golden.py.

A gate list (test/gates/<milestone>.list) holds one test per line:

    <suite>/<name> [budget=<cycles>] [hex=<path>] [tohost=<word index>]
                   [mtime=off|instret] [lockstep=1|0] [irq=<mask>] [dmi=<path>]
                   [harts=<n>] [plic=1]

`#` starts a comment. The defaults follow the riscv-tests layout: the image is
test/riscv-arch-test/build/<suite>/<name>.hex, tohost is word 1024 (PA
0x8000_1000) and the budget is 300,000 cycles. The budget is an upper bound;
the generated tests stop early once tohost is written.

mtime=instret ticks mtime once per 10 retired records on both the golden and
the new core, so a test that reads `time` stays comparable. lockstep=0 marks
a test judged by pass/fail only: it gets no golden artifact and the new-core
wrapper never compares its trace. irq=<mask> pulses those PLIC sources once
early in the run (new core only; such a test must be lockstep=0). dmi=<path>
plays that DMI script hex on the Debug Module (new core only, lockstep=0); the
test then passes once the script has ended and the program has written
tohost = 1. harts=<n> runs the image on an n-hart SoC (boot_soc_harness under
the riscv-tests map, pass = hart 0's tohost; lockstep=0, no mtime or irq).
The single-hart tests run on the default SoC (AIA) unless they are lockstep
(the golden core has no AIA) or use irq; plic=1 puts a pass/fail test that
checks the behaviour without AIA on the PLIC as well.
"""

import re
from dataclasses import dataclass
from pathlib import Path

DEFAULT_BUDGET = 300000
DEFAULT_TOHOST = 1024
EARLY_EXIT_STEP = 1000

_IDENT = re.compile(r"^[A-Za-z0-9_]+$")


@dataclass(frozen=True)
class Entry:
    suite: str
    name: str
    budget: int
    hex: str
    tohost: int
    mtime: str = "off"
    lockstep: bool = True
    irq: int = 0
    dmi: str = ""
    harts: int = 1
    plic: bool = False

    @property
    def key(self) -> str:
        return f"{self.suite}/{self.name}"

    @property
    def ident(self) -> str:
        return f"{self.suite}_{self.name}"

    @property
    def ck_file(self) -> str:
        return f"test/golden/arch/{self.suite}/{self.name}.ck.hex"


def parse(path) -> list:
    entries = []
    seen = set()
    for lineno, raw in enumerate(Path(path).read_text().splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        fields = line.split()
        where = f"{path}:{lineno}"
        if fields[0].count("/") != 1:
            raise ValueError(f"{where}: expected <suite>/<name>, got {fields[0]!r}")
        suite, name = fields[0].split("/")
        if not (_IDENT.match(suite) and _IDENT.match(name)):
            raise ValueError(f"{where}: suite and name must be identifiers")
        opts = {}
        for f in fields[1:]:
            if "=" not in f:
                raise ValueError(f"{where}: expected key=value, got {f!r}")
            k, v = f.split("=", 1)
            if k not in ("budget", "hex", "tohost", "mtime", "lockstep", "irq", "dmi", "harts", "plic"):
                raise ValueError(f"{where}: unknown option {k!r}")
            opts[k] = v
        if opts.get("mtime", "off") not in ("off", "instret"):
            raise ValueError(f"{where}: mtime must be off or instret")
        if opts.get("lockstep", "1") not in ("0", "1"):
            raise ValueError(f"{where}: lockstep must be 0 or 1")
        budget = int(opts.get("budget", DEFAULT_BUDGET))
        if budget <= 0 or budget % EARLY_EXIT_STEP:
            raise ValueError(f"{where}: budget must be a positive multiple of {EARLY_EXIT_STEP}")
        e = Entry(
            suite=suite,
            name=name,
            budget=budget,
            hex=opts.get("hex", f"test/riscv-arch-test/build/{suite}/{name}.hex"),
            tohost=int(opts.get("tohost", str(DEFAULT_TOHOST)), 0),
            mtime=opts.get("mtime", "off"),
            lockstep=opts.get("lockstep", "1") == "1",
            irq=int(opts.get("irq", "0"), 0),
            dmi=opts.get("dmi", ""),
            harts=int(opts.get("harts", "1")),
            plic=opts.get("plic", "0") == "1",
        )
        if e.irq and e.lockstep:
            raise ValueError(f"{where}: irq needs lockstep=0")
        if e.dmi and e.lockstep:
            raise ValueError(f"{where}: dmi needs lockstep=0")
        if e.harts < 1:
            raise ValueError(f"{where}: harts must be at least 1")
        if e.harts > 1 and (e.lockstep or e.mtime != "off" or e.irq):
            raise ValueError(f"{where}: harts > 1 needs lockstep=0 and no mtime or irq")
        if e.key in seen:
            raise ValueError(f"{where}: duplicate entry {e.key}")
        seen.add(e.key)
        entries.append(e)
    return entries


def by_suite(entries) -> dict:
    out = {}
    for e in entries:
        out.setdefault(e.suite, []).append(e)
    return out
