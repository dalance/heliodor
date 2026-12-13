# Generate the ASAP7 views of the 2P SRAM macros with ORFS's FakeRAM2.0:
#   python3 fakeram.py <out dir>
# Writes lef/ and lib/ under <out dir>. FakeRAM2.0's dual-port RAM has no
# enables and no write mask, so these macros are built from its parts: port A
# reads (ce_a), port B writes with a bit mask and reads back (ce_b, we_b,
# mask_b). The timing is FakeRAM2.0's: one access time for every size.
import io
import re
import sys
from pathlib import Path

sys.path.insert(0, "/OpenROAD-flow-scripts/tools/FakeRAM2.0")
sys.path.insert(0, "/OpenROAD-flow-scripts/tools/FakeRAM2.0/utils")

from orfs_asap7.generate import ASAP7_PROCESS_CONFIG, ASAP7_TIMING_CONFIG
from utils.class_process import Process
from utils.lef_exporter import LefExporter
from utils.memory_config import MemoryConfig
from utils.ram import RAM
from utils.ram_liberty_exporter import RAMLibertyExporter
from utils.rw_port_group import RWPortGroup
from utils.timing_data import TimingData

WIDTH = 32
DEPTHS = [256, 512, 1024]


class Ram2p(RAM):
    def __init__(self, mem_config, process, timing):
        RAM.__init__(self, mem_config, process, timing)
        for p in "ab":
            g = RWPortGroup(p)
            if p == "b":
                g.set_write_mask_bus("mask_b", WIDTH)
            self.add_rw_port_group(g)
            self.add_misc_port(f"ce_{p}")
        # The gaps between pin groups are sized for a single port's three,
        # and two ports with a mask have more, which would push the top pins
        # past the macro's edge.
        self.physical._group_pitch = 0
        self.create_ports()

    def get_num_pins(self):
        # dout, din, addr, we, clk and ce per port, and port B's mask
        return 2 * (2 * WIDTH + self.get_addr_width() + 3) + WIDTH


out = Path(sys.argv[1])
(out / "lef").mkdir(parents=True, exist_ok=True)
(out / "lib").mkdir(parents=True, exist_ok=True)
process = Process(ASAP7_PROCESS_CONFIG)
timing = TimingData(ASAP7_TIMING_CONFIG)
for depth in DEPTHS:
    name = f"heliodor_fakeram7_2p_{depth}x{WIDTH}"
    _, height = process.get_macro_dimensions(WIDTH, depth, 1, 0)
    addr = (depth - 1).bit_length()
    pins = 2 * (2 * WIDTH + addr + 3) + WIDTH
    extra = max(0.0, (pins + 1) * process.pin_pitch_um + 2 * process.y_offset - height)
    cfg = MemoryConfig.from_json(
        {"name": name, "width": WIDTH, "depth": depth, "banks": 1, "additional_height": extra})
    ram = Ram2p(cfg, process, timing)
    lib = io.StringIO()
    RAMLibertyExporter(ram).export(lib)
    # A fixed date, so that the same macro gives the same file.
    text = re.sub(r'date : "[^"]*"', 'date : "1970-01-01"', lib.getvalue())
    (out / "lib" / f"{name}.lib").write_text(text)
    with open(out / "lef" / f"{name}.lef", "w") as f:
        LefExporter(ram).export(f)
