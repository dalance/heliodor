# Synthesis

The design is synthesizable. Two flows in the repository synthesize it: Vivado
for an FPGA part, and OpenROAD for an ASIC down to the layout. Both are working
examples of a synthesis build for another tool.

Two things matter for any synthesis build:

- **No defines.** Do not define `HELIODOR_CHK` or `HELIODOR_OBS`. The checkers and
  the logic that only feeds the observation ports then do not exist, which removes
  a large part of the netlist; see [Observation ports](architecture.md#observation-ports).
  Leave the observation outputs unconnected.
- **Memories.** The cache and L2 data arrays, the L2 tags and the branch
  predictor tables are SRAMs, and each is an instance of `sram_1r1w` or
  `sram_1r1w_wm`: one read port with a registered read, one write port (with a
  write mask in `sram_1r1w_wm`), read-old when a row is read and written in the
  same cycle, and no reset. On an FPGA they map to block RAM or URAM. For a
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
With Vivado 2021.2 on that part, the N=1 W2 SoC with the L2 comes to about 303,000
LUTs, 108,000 flip-flops, 96 block RAM tiles, one URAM and 124 DSP blocks, and
`synth_design` takes about 15 minutes. A 4-wide core alone is about 605,000 LUTs.
These figures change as the design changes; use them as an order of magnitude.

## ASIC (IHP SG13G2) {#asic}

The scripts in `synth/orfs/` take one core from RTL to GDS on IHP SG13G2, an
open 130 nm process, with [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts)
(ORFS). The core is the same top as the Vivado `core_w2` and `core_w4` targets:
the functional ports only, without the L2.

```bash
veryl build
synth/orfs/fetch_sram.sh                       # the SRAM macros, once
NUM_CORES=4 synth/orfs/run.sh core_w2 finish   # synthesis through GDS on four threads
```

ORFS runs from its Docker image (`openroad/orfs:latest`, or `ORFS_IMAGE`).
`run.sh` stages the sources, the macros and the flow configuration under
`$HELIODOR_ORFS_DIR/<target>` (default `$TMPDIR/heliodor_orfs`), which the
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
facing the logic: the I-cache arrays at the top, the BTB on the left,
the direction predictor at the bottom and the D-cache data on the right. Each
group takes as few rows or columns as fit its edge. The gaps
between macros are wide enough for a power stripe, so the standard cell rows in
them are powered. The figure colors each tile of the core by the unit with the
most cell area in it, with the colors of the [block diagram](architecture.md);
the paler a tile, the fewer cells it holds.

The flow configuration in `synth/orfs/config.mk` keeps the design routable
rather than small:

- The core is sized for 45% utilization, and the placer spreads the cells to a
  density of 0.55.
- Routing goes up to TopMetal1, the only vertical layer that crosses the
  macros freely.
- The clock period is 30 ns (`constraint.sdc`).

### Results

For the 2-wide core:

| | |
|---|---|
| Die | 9.8 mm × 9.8 mm |
| Standard cell area | 29.9 mm² |
| SRAM macro area | 11.3 mm² (91 macros) |
| Utilization | 43% |
| Minimum clock period | 36.2 ns (setup slack −6.2 ns at 30 ns) |
| Power | 1.03 W (OpenROAD estimate) |
| Worst IR drop | 16 mV (1.3%) |
| Detailed routing violations | 0 |

The run takes about 30 hours on four threads: about 10 hours in the timing
repair after global routing and 7 in detailed routing.
Timing does not close at 30 ns, and a few antenna, hold, slew and capacitance
violations remain. These figures change as the design changes; use them as an order
of magnitude.

![Signal routing of the 2-wide core](img/layout.png)

The die with its signal routing: Metal2 in blue, Metal3 in green, Metal4 in
orange and Metal5 in red. The power grid above them is left out.

<img src="img/layout_macro.png" alt="The corner of a D-cache macro" width="49%"> <img src="img/layout_cells.png" alt="The transistors of the logic cells" width="49%">

Left, 120 µm around the lower left corner of a D-cache macro (top right) in the
platform's layer colors up to Metal3: the cells on the left, and the wires from
the pins along the bottom edge of the macro. Right, 30 µm of the densest logic
with only the well, active area, gate and contact layers; the filler and decap
cells are left out.

The GDS is `work/results/ihp-sg13g2/heliodor_<target>/base/6_final.gds` in the
staging directory. To view it, open it in [KLayout](https://www.klayout.de/) and
load the layer properties `platforms/ihp-sg13g2/sg13g2.lyp` of ORFS (File, Load
Layer Properties). `synth/orfs/images.sh <target>` redraws the floorplan and
these figures from a finished run.
