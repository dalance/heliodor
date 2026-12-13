# Synthesis

The design is synthesizable. Two flows in the repository synthesize it: Vivado
for an FPGA part, and OpenROAD for an ASIC down to the layout. Both are working
examples of a synthesis build for another tool.

Two things matter for any synthesis build:

- **No defines.** Do not define `HELIODOR_CHK` or `HELIODOR_OBS`. The checkers and
  the logic that only feeds the observation ports then do not exist, which removes
  a large part of the netlist; see [Observation ports](architecture.md#observation-ports).
  Leave the observation outputs unconnected.
- **Memories.** The cache and L2 data arrays, the L2 tags, the branch
  predictor tables and the second-level TLBs are SRAMs, and each is an
  instance of `sram_1r1w` or `sram_1r1w_wm`: one read port with a registered
  read, one write port (with a write mask in `sram_1r1w_wm`), read-old when a
  row is read and written in the same cycle, and no reset. On an FPGA they map to block RAM or URAM. For a
  technology with SRAM macros, replace these two modules with macro wrappers of
  the same names and ports, as the [ASIC flow](#asic) does.

## FPGA (Vivado) {#fpga}

The scripts in `synth/vivado/` run Vivado out-of-context synthesis of the N=1 W2
SoC or of a core on its own.

```bash
veryl build
synth/vivado/run.sh soc_w2_l2 8     # the N=1 W2 SoC with the L2; the second argument is the thread count
```

`run.sh` takes the target as its first argument:

| Target | Content |
|---|---|
| `soc_w2` | The N=1 W2 SoC with the L2 as a black box |
| `soc_w2_l2` | The same SoC including the L2 |
| `core_w2`, `core_w4` | One core with its functional ports only |
| `core_w2_obs`, `core_w4_obs` | One core with the observation outputs kept alive, to cost a top that exports them |

It needs Vivado and its license: set `VIVADO_BIN` and `SYN_PART` (default
`xcku15p-ffve1517-2-e`) if yours differ from the defaults in the script. It reads `heliodor.f`, so run
`veryl build` first, and it writes its reports to `synth/vivado/out/<target>/`.
With Vivado 2021.2 on that part, the N=1 W2 SoC with the L2 comes to about 376,000
LUTs, 151,000 flip-flops, 64 block RAM tiles, 33 URAMs and 124 DSP blocks, and
`synth_design` takes about an hour on four threads. The 2-wide core alone is about
298,000 LUTs and 108,000 flip-flops, the 4-wide core about 606,000 LUTs and 162,000
flip-flops.
These figures change as the design changes; use them as an order of magnitude.

## ASIC (IHP SG13G2) {#asic}

The scripts in `synth/orfs/` take one core from RTL to GDS on IHP SG13G2, an
open 130 nm process, with [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts)
(ORFS). The core is the same top as the Vivado `core_w2` and `core_w4` targets:
the functional ports only, without the L2.

```bash
veryl build
synth/orfs/ihp-sg13g2/fetch_sram.sh            # the SRAM macros, once
NUM_CORES=4 synth/orfs/run.sh core_w2 finish   # synthesis through GDS on four threads
```

ORFS runs from its Docker image (`openroad/orfs:latest`, or `ORFS_IMAGE`).
`run.sh` stages the sources, the macros and the flow configuration under
`$HELIODOR_ORFS_DIR/<target>` (default `synth/orfs/ihp-sg13g2/out`), which the
container must be able to mount, and leaves the ORFS results, logs and reports
under `work/` there. The make targets after the design target are ORFS stages
(`synth`, `floorplan`, `place`, `cts`, `route`, `finish`); a later stage reruns
only what is out of date.

### Memories

`fetch_sram.sh` downloads the dual-port SRAM macros of the IHP open PDK (256, 512
and 1024 rows of 32 bits), which ORFS does not ship. `synth/orfs/rtl/` replaces
`sram_1r1w` and `sram_1r1w_wm` with modules of the same names and ports built on
them: a wide or deep array becomes a grid of macros, and a narrow one packs
several rows into one macro row. `synth/orfs/test/tb_sram_1r1w.sv` runs these
modules in lockstep with the generated ones on random traffic.

### Floorplan

![Floorplan of the 2-wide core](img/floorplan.svg)

The macros are placed by hand along the core edges, each with its pin edge
facing the logic: the I-cache arrays at the top, the instruction-side
second-level TLB (I-STLB) and the BTB on the left, the direction predictor at
the bottom, and the data-side one (D-STLB) and the D-cache data on the
right. Each group takes as few rows or columns as fit its edge. The gaps
between macros are wide enough for a power stripe, so the standard cell rows
in them are powered. The figure colors each tile of the core by the unit with the
most cell area in it, with the colors of the [block diagram](architecture.md);
the paler a tile, the fewer cells it holds.

The flow configuration in `synth/orfs/ihp-sg13g2/platform.mk` keeps the design routable
rather than small:

- The core is sized for 45% utilization, and the placer spreads the cells to a
  density of 0.55.
- Routing goes up to TopMetal1, the only vertical layer that crosses the
  macros freely.
- The clock period is 30 ns (`constraint.sdc`).

### Post-route ECO

The flow repairs hold after clock tree synthesis and global routing, on
parasitics estimated from the placement and the global routes. On the
parasitics extracted from the detailed routing, 732 endpoints of the 2-wide core
still miss hold by up to 1.7 ns, all but ten of them at the data inputs of the
SRAM macros. `eco.sh` repairs them on the routed design and routes only what
the repair changes:

```bash
NUM_CORES=4 synth/orfs/eco.sh core_w2   # after run.sh core_w2 finish
```

`eco.tcl`, which it runs, extracts the parasitics of the routed design and
repairs hold on them with a margin of 0.1 ns. The routed cells stay fixed while
the detailed placer places the new buffers in the gaps between them. The global
router runs in incremental mode around the repair and routes only the nets the
repair changed, and the detailed router routes only the nets without wires and
keeps the rest. Two details keep the routing incremental:

- `pin_access` runs after the incremental global routing ends. Inside it, the
  new access points mark every net as changed, and the global router drops the
  detailed routing of all of them.
- The detailed router runs with `-no_pin_access`, so the access points are
  computed once. The router keeps them and updates them for the cells the
  antenna repair adds and moves.

`eco.tcl` also works around a bug in the detailed router of the ORFS image used
here (built 2026-11-26), which stops a routing pass over existing wires with
DRT-1231 on some macro pins. The first pass splits the die into workers of 7
gcells. When a macro edge lies on a worker boundary and an old wire ends or
drops a via on it inside a pin, the worker across the boundary takes the pin
and finds no access point for it. The script routes those few nets again from
their guides, which a router without the bug does not need.

Antenna repair then alternates with detailed routing until no violation
remains, and `eco.sh` runs the fill, report and GDS stages again on the result.
The routed design before the first ECO is kept as `5_2_route_pre_eco.odb`.
For the 2-wide core the ECO inserts 1,729 hold buffers and 80 diodes and ends
with no hold, antenna or detailed routing violations.

### Results

For the 2-wide core:

| | |
|---|---|
| Die | 11.0 mm × 11.0 mm |
| Standard cell area | 34.7 mm² |
| SRAM macro area | 15.9 mm² (139 macros) |
| Utilization | 42% |
| Minimum clock period | 33.1 ns (setup slack −3.1 ns at 30 ns) |
| Power | 1.14 W (OpenROAD estimate) |
| Worst IR drop | 16 mV (1.4%) |
| Detailed routing violations | 0 |

The run takes about 38 hours on four threads: about 15 hours in the timing
repair after global routing and 8 in detailed routing. The ECO adds about 5
hours, and the final report after it 3. Timing does not close at 30 ns, and
slew and capacitance violations remain. These figures change as the design changes; use them as an order
of magnitude.

![Layout of the 2-wide core](img/layout.png)

The die with a few layers, each shaded by its density: the active area of the
cells in green, Metal5 in red where the routing is dense, Via3 in blue, which
shows the structure of the macros, and the upper vias of the power grid in
yellow and white. The filler and decap cells are left out.

<img src="img/layout_macro.png" alt="The corner of a D-cache macro" width="49%"> <img src="img/layout_cells.png" alt="The transistors of the logic cells" width="49%">

Left, 120 µm around the lower left corner of a D-cache macro (top right): the
cells on the left, and the Metal2 wires from the pins along the bottom edge of
the macro. Right, 30 µm of the densest logic. Both show the active area in
green, the gates in red, the contacts in white, Metal2 in blue and Via4 in
yellow, without the filler and decap cells.

The GDS is `work/results/ihp-sg13g2/heliodor_<target>/base/6_final.gds` in the
staging directory. To view it, open it in [KLayout](https://www.klayout.de/) and
load the layer properties `platforms/ihp-sg13g2/sg13g2.lyp` of ORFS (File, Load
Layer Properties). `synth/orfs/ihp-sg13g2/images.sh <target>` redraws the
floorplan and these figures from a finished run.
