# SoC integration

`heliodor_soc_smp` (in `src/core/heliodor_soc_smp.veryl`) is the system you
integrate: 1, 2, 4 or 8 cores, the L2 cache and coherence directory, the memory
controller, the CLINT, the external interrupt controller (an APLIC and an IMSIC
per hart, or a PLIC), a UART, a Debug Module, and an I/O path with a DMA engine
and an IOMMU. Its outside interface is one AXI4 master port for memory, a second
AXI4 master port for external devices, an AXI4 slave port for DMA from outside,
interrupt inputs, an APB slave port for the debugger, and observation outputs.

![Block diagram of heliodor_soc_smp](img/soc.svg)

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `N_HARTS` | 2 | Number of harts: 1, 2, 4 or 8 |
| `CORE` | `soc_pkg::CoreSel::W2` | Core configuration: `W2` or `W4` (see [Configuration](configuration.md)) |
| `RESET_PC` | `64'h8000_0000` | First fetch address of every hart after reset |
| `PMA_N`, `PMA_REGIONS` | one empty region | Physical memory attribute table (see [Memory map and PMA](#memory-map-and-pma)) |
| `MTIME_SRC`, `MTIME_DIV` | `soc_pkg::MTIME_CYCLE`, 10 | Source and divider of `mtime` (see [Time and interrupts](#time-and-interrupts)) |
| `AXI_WB_N` | `2 * N_HARTS` | Write-buffer entries of the AXI4 master |
| `L2_IDX_W` | 11 | log2 of the number of L2 sets, each four 64-byte ways: 11 is 512 KiB |
| `DM_BASE` | `'h4000` | Base address of debug memory, a `pma_pkg::Pa` (see [Debug](#debug)) |
| `IRQ_ARCH` | `soc_pkg::IrqArch::AIA` | External interrupt architecture: `AIA` (an APLIC and an IMSIC per hart) or `PLIC` (see [Time and interrupts](#time-and-interrupts)) |
| `IMSIC_IDS` | 255 | Interrupt identities of each IMSIC interrupt file: 63, 127, 191 and so on up to 2047 (a multiple of 64, minus 1). Used with `AIA` only. |
| `GEILEN` | 1 | Guest interrupt files per hart, 0 to 63. Used with `AIA` only; with `PLIC` the core has none. |
| `IO_SLOTS` | `soc_pkg::IO_SLOTS` (4) | I/O operations in flight on the memory side, 0 to 8: line operations of the [I/O path](#io-path). 0 removes the I/O path, and `IO_SLV`, `DMA_EN` and `IOMMU_EN` then have to be 0. |
| `IO_SLV` | 1 | The [I/O slave port](#io-slave-port) |
| `IO_ID_W`, `DID_W` | 4, 8 | ID width of the I/O slave port; width of the device ID in its `AxUSER` |
| `DMA_EN` | 1 | The [DMA engine](#dma-engine) |
| `IOMMU_EN` | 1 | The [IOMMU](#iommu) in front of the I/O path |
| `IOTLB_N` | 16 | Entries of the IOMMU's IOTLB |
| `RNMI_EN` | `soc_pkg::RNMI_EN` (1) | Smrnmi and Smdbltrp in every hart, and the `i_rnmi` inputs (see [Errors and RNMI](#errors-and-rnmi)) |
| `RNMI_IRQ_VEC`, `RNMI_EXC_VEC` | `RESET_PC + 0x3f00`, `RESET_PC + 0x3f80` | RNMI interrupt and exception vectors: by default the last 256 bytes of a 16 KiB boot ROM |
| `RERI_EN` | `soc_pkg::RERI_EN` (1) | The RERI error banks |
| `ECC_EN` | `soc_pkg::ECC_EN` (0) | Check bits on the core and L2 SRAM arrays |
| `UART_WRCNT` | 0 | Test aid: a read of `UART + 0x100` returns the number of UART writes |
| `BP_ORACLE`, `BP_ORACLE_FILE` | 0, `""` | Measurement aid: a branch-prediction oracle in every core, for measuring the prediction ceiling of a single hart. Needs `HELIODOR_OBS`. Leave it at 0. |

`AXI_ID_W`, the width of the AXI ID, is a constant of the module:
`$clog2(N_HARTS * (D_SPH + 1) + 1 + IO_SLOTS)`, where `D_SPH` is the number of
D-cache miss entries of a core (`MSHR_N` of the core configuration: 6 for `W2`, 4
for `W4`). It cannot be overridden.

The power-on default of `PMA_REGIONS` is a single all-zero region. You must pass a
real table.

## Ports

### Clock and reset

`clk` is a rising-edge clock. `rst` is an asynchronous, active-low reset. The
project is built with `clock_type = "posedge"` and `reset_type = "async_low"`.

### AXI4 master port

The port is flat, with the usual names: `o_axi_ar*`/`i_axi_ar*`, `o_axi_aw*`,
`o_axi_w*`, `i_axi_r*`, `i_axi_b*` (for example `o_axi_arvalid`,
`i_axi_arready`, `o_axi_araddr`, `i_axi_rdata`).

| Item | Value |
|---|---|
| Data width | 64 bits |
| Address width | `pma_pkg::PALEN` bits, 40 by default (the physical address, unmodified) |
| ID width | `AXI_ID_W` |
| `AxSIZE`, `AxBURST` | 3 (8 bytes), INCR |
| `AxLOCK`, `AxPROT`, `AxQOS` | 0 |
| `AxCACHE` | `4'b0011` |
| `RREADY`, `BREADY` | always 1 |

The SoC only ever issues these transactions:

- **Line read**: `ARLEN` is 7, the address is the 64-byte line base.
- **Uncached read** (a ROM word, or a non-cacheable DRAM access): `ARLEN` is 0,
  and the address is aligned down to 8 bytes.
- **Write**: one INCR burst inside one 64-byte line, covering the lanes whose
  strobe is set: `AWADDR` is the line base plus 8 times the first lane, and
  `AWLEN` is the last lane minus the first lane. A whole-line write-back has
  `AWLEN` 7; a single store has `AWLEN` 0. `WSTRB` carries the byte enables.

#### What the slave must provide

- Accept the requests above. WRAP and FIXED bursts, exclusive access and
  narrow transfers are not used.
- `ARID` is the number of the `mem_ctrl` slot that issued the read. Each hart
  has `D_SPH` data slots, one per D-cache miss entry, and one instruction slot.
  Data slot `k` of hart `h` is `k * N_HARTS + h`, the instruction slot of hart
  `h` is `N_HARTS * D_SPH + h`, the debug System Bus Access slot is
  `N_HARTS * (D_SPH + 1)`, and I/O slot `k` is `N_HARTS * (D_SPH + 1) + 1 + k`.
  Uncached reads use data slot 0; the other data slots and the I/O slots issue
  line reads only. A slot has at most one read outstanding. Reads with
  different IDs may complete in any order; reads with the same ID must return in
  order.
- `AWID` is always 0, so writes must complete and be observed in order.
- A read of a line must observe every earlier write the SoC has issued to that
  line. The SoC enforces this itself: it holds back a read of a line while a
  write to the same line has not received its `B` response.
- Hold the response data stable per the AXI rules. The master never stalls `R`
  or `B`.
- The master does not depend on more than one outstanding transaction, so a
  simple slave works. `src/peripheral/axi4_sram.veryl` is an example: a
  burst-at-a-time slave over a dual-port RAM, usable as an FPGA block RAM front
  end or for bring-up.

#### Error responses

An error response (`RRESP` or `BRESP` not OKAY) sets a sticky bit of
`o_axi_err`: bit 0 for `RRESP`, bit 1 for `BRESP`, bit 2 for a protocol fault of
the slave (an unexpected `R` beat, a misplaced `RLAST`, or `BID` other than 0).
`o_axi_err` is 0 in a healthy system.

A read error also reaches the instruction that waits for the data, as a precise
exception. A line whose read ends with an error is not installed in any cache.

| The read | Result |
|---|---|
| Uncached read for a load (a ROM word, a non-cacheable DRAM access) | Load access fault |
| Line fill for a load, an LR or a vector load | Load access fault |
| Line fill for an AMO, including `amocas` | Store/AMO access fault |
| Line fill for a page-table walk | The access fault of the access that caused the walk |
| Instruction fetch, a line fill or an uncached ROM read | Instruction access fault |
| Line fill for a committed store (a read for ownership of a partially written line) | No exception: the store is dropped |
| Prefetch | No exception |

A store completes when the memory side accepts it, so a write error (`BRESP`) has
no instruction to report to and only sets the sticky bit.

Both DRAM and boot ROM are reached through this port; see the memory map.

### External MMIO port

A second AXI4 master, separate from the memory port, serves the PMA regions of
target `EXT`: devices outside the SoC, such as a PCIe window or the integrator's
own peripherals. Its signals are `o_mmio_ar*`/`i_mmio_ar*`, `i_mmio_r*`/`o_mmio_rready`,
`o_mmio_aw*`/`i_mmio_aw*`, `o_mmio_w*`/`i_mmio_wready` and
`i_mmio_b*`/`o_mmio_bready`: valid and ready, the address, `AxSIZE`, `AxPROT`,
the data, the strobes and the response. The port has no ID, length, burst or
last signal.

| Item | Value |
|---|---|
| Data width | 64 bits, the bytes in their lanes |
| Address width | `pma_pkg::PALEN` bits |
| Transfer | One beat, naturally aligned. `AxSIZE` and the low address bits come from the size of the access (1 to 8 bytes). |
| `AxPROT` | 0 |
| `RREADY`, `BREADY` | always 1 |
| Outstanding | One transaction over the whole port: a read or a write waits for the `R` or `B` of the previous one |

An access to an `EXT` region is non-cacheable and strongly ordered, like an `IO`
region. Because the port carries one transaction at a time, a read never passes
an earlier write. A read error (`RRESP` not OKAY) raises a load access fault on
the load and sets bit 0 of `o_mmio_err`. A store completes for the hart when the
port accepts it, so a write error (`BRESP` not OKAY) only sets bit 1 of
`o_mmio_err`. Both bits are sticky.

If the PMA table has no `EXT` region, leave the port unconnected: its inputs
default to 0. `tb/mmio_slave_model.veryl` is a simple slave used by the tests of
the port.

### I/O slave port {#io-slave-port}

With `IO_SLV` (the default), an AXI4 slave port takes DMA from devices outside
the SoC into the [I/O path](#io-path). Its signals are `i_io_aw*`/`o_io_awready`,
`i_io_w*`/`o_io_wready`, `o_io_b*`/`i_io_bready`, `i_io_ar*`/`o_io_arready` and
`o_io_r*`/`i_io_rready`: valid and ready, ID, address, `AxLEN`, `AxSIZE`,
`AxBURST`, `AxUSER`, the data, the strobes, `WLAST`, the response and `RLAST`.

| Item | Value |
|---|---|
| Data width | 64 bits |
| Address width | `pma_pkg::PALEN` bits |
| ID width | `IO_ID_W` |
| `AxBURST`, `AxSIZE` | INCR, or WRAP of 2, 4, 8 or 16 beats from an address aligned to `AxSIZE`; `AxSIZE` 0 to 3. FIXED, a larger `AxSIZE` or another WRAP answers SLVERR on every beat. |
| `AxUSER` | `{pv, pid[7:0], did[DID_W-1:0]}`: the PASID and the device ID that the IOMMU uses |
| Exclusive access | Not supported: an exclusive access gets OKAY, which is the failure answer |
| Ordering | `R` returns the bursts in `AR` order, `B` the bursts in `AW` order |

A burst addresses `DRAM` (by the PMA table), or, as a write of four bytes at
offset 0 of a page, an IMSIC window: that write is an MSI with the identity in
the data. Any other address answers DECERR. A read of a line observes every
earlier write to it by the harts and by the port, and a write completes (`B`)
once the memory side has taken it, after which no read observes the old data.
An MSI is sent only after every earlier write of the port has completed.

If nothing drives the port, leave it unconnected: its inputs default to 0.

### Interrupts and time

| Port | Direction | Meaning |
|---|---|---|
| `i_ext_irq_src` | in, 32 bits | External interrupt sources: bit `i` is source `i` of the APLIC (or the PLIC). Bit 10 is ORed with the UART's interrupt, bits 12 and 13 with the DMA engine's (`DMA_EN`) and bits 14 to 16 with the IOMMU's (`IOMMU_EN`) and bits 17 and 18 with the RERI banks' (`RERI_EN`), so use the other bits (1 to 31 are valid sources; bit 0 is not a source). |
| `i_mtime_tick` | in | One `mtime` tick per cycle it is high, when `MTIME_SRC` is `MTIME_EXTERNAL` |
| `i_rnmi` | in, one bit per hart | RNMI request of each hart (`RNMI_EN`), level |
| `o_crit_err` | out, one bit per hart | The hart is in the Smdbltrp critical-error state and has stopped |

### Entropy source

The `seed` CSR (Zkr) of every hart reads from one entropy input of the SoC.

| Port | Direction | Meaning |
|---|---|---|
| `i_es_valid` | in | A 16-bit entropy word is offered |
| `i_es_data` | in, 16 bits | The word |
| `o_es_ready` | out | The word is taken in a cycle where both `i_es_valid` and `o_es_ready` are high |

Each hart buffers one word. The SoC offers the input to the harts in turn and
moves on when the hart takes the word or its buffer is full. A `seed` read
returns the buffered word as ES16 and empties the buffer, or WAIT when it is
empty. The source must deliver conditioned, full-entropy words and does its own
health testing: the core never reports BIST or DEAD. If nothing drives the
input, leave it unconnected: every `seed` read returns WAIT. The arch-test and
boot harnesses drive it from a 16-bit LFSR, so runs stay reproducible.

### UART

`o_uart_tx_valid` and `o_uart_tx_data[7:0]` pulse when software writes the UART
transmit register. The UART has no receive pin: its receive side is tied off.

### Debug port

`i_dm_rst` and the APB slave port `i_dm_psel`, `i_dm_penable`, `i_dm_pwrite`,
`i_dm_paddr[8:0]`, `i_dm_pwdata[31:0]`, `i_dm_pstrb[3:0]`, `i_dm_pprot[2:0]`,
`o_dm_pready`, `o_dm_prdata[31:0]`, `o_dm_pslverr`. See [Debug](#debug).

### Observation outputs

These outputs carry data only in a build that defines `HELIODOR_OBS` (the
checker flags also need `HELIODOR_CHK`). Without the define they read zero and
the functional design is the same; see
[Observation ports](architecture.md#observation-ports).

| Port | Content |
|---|---|
| `o_retire` | `retire_pkg::RetireRec`, indexed `hart * RET_LANES + lane` (`soc_pkg::RET_LANES` is 4; a core with fewer lanes leaves the upper lanes invalid) |
| `o_retire_dm` | Per hart: this cycle's retire records were retired in Debug Mode |
| `o_irq_evt` | Per hart: interrupt events |
| `o_core_chk` | Per hart: sticky invariant-checker flags (`soc_pkg::CHK_W` bits); all zero in a correct run |
| `o_core_perf` | Per hart: event wires (`soc_pkg::PERF_W` bits) |
| `o_mc_perf` | `soc_pkg::McPerf`: event wires of the AXI master |
| `o_io_obs` | Two `soc_pkg::IoObs`: the device-side CLINT, APLIC, PLIC or UART access of this cycle, `[0]` a read and `[1]` a write |
| `o_dm_obs` | `soc_pkg::DmObs`: Debug Module events |

Leave the observation outputs unconnected in a product design, and do not define
`HELIODOR_OBS` or `HELIODOR_CHK`. Testbenches use the outputs to compare retire
streams and to check invariants.

### Verification inputs

`i_dbg_retire_limit_en`, `i_dbg_retire_limit`, `i_dbg_irq_mask` and
`i_dbg_irq_allow` (one bit or one 64-bit value per hart) let a testbench replay a
reference interrupt schedule. They default to 0, which disables them, and are
unrelated to the Debug Module. They act only in a build that defines
`HELIODOR_OBS`.

## Memory map and PMA {#memory-map-and-pma}

Every physical address decision in the core and the SoC (cacheable or not, which
atomics are allowed, whether the address is backed, whether fetch is permitted,
whether the access goes to AXI or to a device) is made by one function,
`pma_check`, over the table `PMA_REGIONS`. A region is a naturally aligned
power-of-two block: an address hits when `(pa & mask) == base`. An address that
hits no region is a hole: accessing it raises an access fault. Addresses and
masks are `pma_pkg::Pa` values, `pma_pkg::PALEN` (40) bits wide, and an address
with a bit set above `PALEN` is a hole too. `PALEN` sizes every physical address,
line address, tag and AXI address in the design; change that one constant to use
a different width, with PMA table values and a platform that agree with it.

`pma_pkg::PmaRegion` is `{base, mask, attr}`, and `attr` holds:

| Field | Meaning |
|---|---|
| `target` | `DRAM`, `ROM`, `IO`, `DEBUG` or `EXT` |
| `backed` | The region exists |
| `cacheable`, `coherent` | Cacheable in the L1 caches; kept coherent by the directory |
| `executable` | Instruction fetch allowed |
| `amo` | `NONE`, `LRSC` or `FULL` |
| `idempotent` | A speculative read is allowed |
| `io_ordered` | Strongly ordered, non-speculative |
| `misaligned_ok` | Misaligned accesses are handled in hardware |
| `pte_ok` | Page tables may live here |
| `cbo_ok` | Cache-block operations are allowed |

A hole reads as all zeros, so it is not backed and not executable.

The table must satisfy these rules (`pma_table_err` returns a bit per violated
rule, 0 for a legal table; the SoC does not check it, so call it in a test):

- Each region is a power-of-two size of at least 4 KiB, aligned to its size.
- Regions do not overlap.
- `executable` requires `idempotent`.
- `pte_ok` requires `cacheable` and `coherent`.
- `amo` other than `NONE` requires `cacheable`.
- An `EXT` region is neither `executable` nor `cacheable`.

`DRAM` and `ROM` regions are served through the AXI4 port, and `EXT` regions
through the external MMIO port. `IO` and `DEBUG` regions are served inside the
SoC. The devices are decoded by fixed address windows inside the `IO` regions,
so an `EXT` region never reaches an internal device. Give an `EXT` region
`misaligned_ok` 0, because the port transfers only naturally aligned accesses.

| Region | Base | Size in the reference table | Target |
|---|---|---|---|
| Boot ROM | `0x0000_0000` | 16 KiB | `ROM`, executable, uncached |
| Debug code | `DM_BASE` (`0x4000`) | 4 KiB | `DEBUG`, executable |
| Debug data | `DM_BASE + 0x1000` | 4 KiB | `DEBUG`, io-ordered |
| CLINT | `0x0200_0000` | 64 KiB | `IO` |
| IOMMU (`IOMMU_EN`) | `0x0301_0000` | 4 KiB | `IO` |
| RERI error banks (`RERI_EN`) | `0x0304_0000` | 4 KiB per bank, `N_HARTS + 1` banks | `IO` |
| Power controller | `0x0305_0000` | 4 KiB | `IO` |
| APLIC machine domain (`AIA`) or PLIC (`PLIC`) | `0x0C00_0000` | 4 MiB | `IO` |
| APLIC supervisor domain (`AIA`) | `0x0D00_0000` | 16 KiB | `IO` |
| UART | `0x1000_0000` | 4 KiB | `IO` |
| DMA engine (`DMA_EN`): supervisor and machine page | `0x1001_0000` | 8 KiB | `IO` |
| IMSIC machine window (`AIA`) | `0x2400_0000` | 1 MiB | `IO` |
| IMSIC supervisor and guest window (`AIA`) | `0x2800_0000` | 1 MiB | `IO` |
| External MMIO | `0x4000_0000` in `MAP_EXT` | 1 GiB | `EXT`, uncached, io-ordered |
| DRAM | `0x8000_0000` | 32 MiB in the Linux boot harness | `DRAM`, cacheable, coherent, executable, full atomics |

The reference tables are in `tb/tb_platform_pkg.veryl`:

| Table | Content |
|---|---|
| `MAP_HV` | Boot ROM, 32 MiB of DRAM and the AIA devices: for the guest boot under the hypervisor |
| `MAP_LINUX` | `MAP_HV` with the RERI banks and the power controller: for the Linux boots on the default SoC |
| `MAP_BOOT` | Boot ROM, 32 MiB of DRAM and the PLIC devices only |
| `MAP_AIA` | No ROM, 4 MiB of DRAM and the AIA devices: for the bare-metal tests |
| `MAP_ARCH` | The same with the PLIC devices only |
| `MAP_EXT` | `MAP_ARCH` with a 1 GiB `EXT` region at `0x4000_0000` |
| `MAP_AIA_DMA`, `MAP_AIA_IOMMU` | `MAP_AIA` with the DMA engine's pages, and also the IOMMU's page |
| `MAP_LINUX_IO` | `MAP_HV` with the DMA engine's, the IOMMU's and the power controller's pages: for the Linux image that uses them |
| `MAP_LINUX_64M` | `MAP_LINUX` with 64 MiB of DRAM |

Copy one and change the sizes to match your memory, and add `EXT` regions for
the devices behind the external MMIO port. The device windows (CLINT at
`0x0200_0000`, IOMMU at `0x0301_0000`, power controller at `0x0305_0000`, APLIC or PLIC at `0x0C00_0000`, APLIC
supervisor domain at `0x0D00_0000`, UART at `0x1000_0000`, DMA engine at
`0x1001_0000`, IMSIC at `0x2400_0000` and `0x2800_0000`) are fixed in the SoC;
only their PMA attributes come from the table. A device window that the table
leaves out is a hole to the harts. The IOMMU resets in Bare mode, passing the
I/O path's traffic through untranslated, so software that uses neither the DMA
engine nor the IOMMU needs no entry for them. With `AIA`,
the table must map the APLIC supervisor domain and both IMSIC windows as `IO`,
each window large enough for its harts and files. A debug region must exist at
`DM_BASE` (code) and `DM_BASE + 0x1000` (data) with target `DEBUG`, or the Debug
Module cannot run.

### Devices

| Device | Registers |
|---|---|
| CLINT (SiFive layout) | `msip[h]` at `0x0000 + 4*h`; `mtimecmp[h]` at `0x4000 + 8*h`; `mtime` at `0xBFF8` |
| APLIC (`AIA`, MSI delivery mode) | Two domains of 16 KiB each, machine at `0x0C00_0000` and supervisor at `0x0D00_0000`, with the same layout: `domaincfg` at `0x0000`; `sourcecfg[i]` at `0x0004 + 4*(i-1)`; `mmsiaddrcfg`, `mmsiaddrcfgh`, `smsiaddrcfg`, `smsiaddrcfgh` at `0x1BC0` to `0x1BCC` (machine domain only, locked); `setip` at `0x1C00`, `setipnum` at `0x1CDC`; `in_clrip` at `0x1D00`, `clripnum` at `0x1DDC`; `setie` at `0x1E00`, `setienum` at `0x1EDC`; `clrie` at `0x1F00`, `clrienum` at `0x1FDC`; `setipnum_le` at `0x2000`; `genmsi` at `0x3000`; `target[i]` at `0x3004 + 4*(i-1)`. 31 sources. |
| IMSIC (`AIA`) | One 4 KiB page per interrupt file, with `seteipnum_le` at offset 0; the rest of the page reads zero and ignores writes. In the machine window, page `h` is the machine file of hart `h`. In the supervisor window, page `(h << GW) + g` is the supervisor file (`g` = 0) or guest file `g` of hart `h`, where `GW = $clog2(GEILEN + 1)`. |
| PLIC (`PLIC`) | priority of source `s` at `0x000000 + 4*s`; pending at `0x001000`; enable of context `c` at `0x002000 + 0x80*c`; threshold of context `c` at `0x200000 + 0x1000*c`; claim/complete at `0x200004 + 0x1000*c`. Context `2*h` is hart `h` machine mode, `2*h+1` supervisor mode. 31 sources, 3-bit priorities. |
| UART (16550 subset) | THR/RBR at offset 0, IER at 1, IIR at 2, LSR at 5. Transmit only. |
| DMA engine (`DMA_EN`) | See [DMA engine](#dma-engine) |
| IOMMU (`IOMMU_EN`) | RISC-V IOMMU 1.0 register layout; see [IOMMU](#iommu) |
| RERI (`RERI_EN`) | RISC-V RERI 1.0 error banks; see [Errors and RNMI](#errors-and-rnmi) |
| Power controller | See [Power management](#power-management) |

## Time and interrupts {#time-and-interrupts}

The CLINT produces `mtime`, the timer interrupt (`mtimecmp`) and the software
interrupt (`msip`) of each hart. `IRQ_ARCH` selects how the external interrupts
of the UART (source 10) and `i_ext_irq_src` reach the harts.

With `AIA` (the default), each core has IMSIC interrupt files: a machine file, a
supervisor file and `GEILEN` guest files, each with identities 1 to `IMSIC_IDS`.
The machine and supervisor files drive the machine and supervisor external
interrupts, and the guest files drive `hgeip`. Software reaches the files through
the Smaia and Ssaia CSRs (`miselect`/`mireg` and `mtopei`, `siselect`/`sireg`
and `stopei`, and for the guest file that `hstatus.VGEIN` selects,
`vsiselect`/`vsireg` and `vstopei`). A file takes an interrupt (an MSI) when
something writes the identity to its `seteipnum_le` register: a store of any
hart, which is how Linux sends inter-processor interrupts, or the APLIC.

The APLIC turns the wired sources into MSIs. It has a machine-level root domain
and one supervisor-level child domain, and implements MSI delivery mode only.
Each source is `Inactive`, `Detached`, edge-triggered (rising or falling) or
level-triggered (high or low), as its `sourcecfg` says. The MSI addresses are
fixed: the `mmsiaddrcfg` and `smsiaddrcfg` registers read the IMSIC windows and
are locked from reset, and `target[i]` names the hart, the guest file (supervisor domain only)
and the identity.

The AIA CSRs keep the smallest choices the specification allows: the major
interrupt priorities (`iprio`) and `hviprio1`/`hviprio2` read zero, so the
default priority order applies; `hvien` reads zero; and `mvien` holds the
supervisor software and external interrupt bits only. With `GEILEN` 1 or more,
`mideleg.SGEIP` is read-only 1.

With `PLIC`, the PLIC produces the machine and supervisor external interrupt of
each hart, and the AIA CSRs do not exist (they raise an illegal-instruction
exception).

`MTIME_SRC` selects what advances `mtime`:

| Value | Behavior |
|---|---|
| `MTIME_CYCLE` | One tick every `MTIME_DIV` cycles. With the default `MTIME_DIV = 10` the CLINT's own prescaler is used: a 100 MHz clock gives the 10 MHz time base that the Linux device trees declare (`timebase-frequency = <10000000>`). |
| `MTIME_INSTRET` | One tick per `MTIME_DIV` retired instructions of hart 0. Needs `N_HARTS = 1`, `MTIME_DIV` at least the number of retire lanes, and a build that defines `HELIODOR_OBS` (it counts retire records). It makes the time seen by software independent of microarchitectural timing, which is what a lockstep comparison needs. |
| `MTIME_EXTERNAL` | One tick per cycle in which `i_mtime_tick` is high |
| `MTIME_OFF` | `mtime` stays 0 |

## Errors and RNMI {#errors-and-rnmi}

With `RNMI_EN`, every hart implements Smrnmi and Smdbltrp. `mnstatus.NMIE`
resets to 0 and `mstatus.MDT` to 1. While `NMIE` is clear the hart takes no
interrupt and a trap into machine mode goes to `RNMI_EXC_VEC`, or, with `MDT`
set, is a critical error (`o_crit_err`). With `NMIE` set, an RNMI (from `i_rnmi`
or a RERI bank) enters the handler at `RNMI_IRQ_VEC`, and a trap into machine
mode with `MDT` set (a double trap) enters it too. See [Firmware requirements](#firmware-requirements).

With `RERI_EN`, RISC-V RERI 1.0 error banks sit at `0x0304_0000`, one 4 KiB
page each: the memory system's bank in page 0 (record 0 the L2, record 1 the
AXI4 master port, record 2 the external MMIO port and the I/O path) and hart
`h`'s in page `1 + h` (record 0 the L1I and the STLB, record 1 the L1D). A
bus error on the ports is logged here as well as in `o_axi_err` and
`o_mmio_err`. A record's low-priority signal is interrupt source 17; its
high-priority one is an RNMI of the bank's hart (hart 0 for the memory bank)
with `RNMI_EN`, else source 18. Software tests the path with the records'
`control_i.eid` error injection.

With `ECC_EN`, the L2 data, the L1I data and the STLB carry parity (an error
rereads or refetches, a corrected error), and the L2 tag and directory words and
the L1D data carry SECDED. An uncorrectable error in a dirty L1D line poisons
the line: a load of it takes a hardware-error exception (cause 19), and poisoned
data that leaves the core is reported as an uncontained error. Every error is
logged in the RERI banks. The check bits widen the SRAM arrays; without errors
the timing is the same, except that a store of less than a dword reads the
L1D line first.

## Power management {#power-management}

Power is managed at three levels, all of them always present.

- A WFI holds the hart's fetch until an interrupt is pending and enabled in
  `mie` (whatever `mstatus.MIE`), or the debugger requests a halt. A WRS waits
  the same way, until its reservation is lost, or for at most 256 cycles.
- A hart that waits in a WFI also stops the clock of its core, except the
  D-cache, which keeps answering the coherence probes. The stop clears the
  hart's LR reservation. The FP units and the vector unit stop their clocks
  whenever they have nothing to do. The gates are instances of `clk_gate`
  (`src/core/common/clk_gate.veryl`), which a technology flow replaces with
  its clock-gating cell; the Vivado flow passes the clock through.
- Machine-mode software can power a hart down: its core, L1 caches and TLBs.
  The hart's interrupt files (`AIA`) are outside this domain and keep their
  state, so an MSI to a hart that is off is kept and can wake it. Software
  that never writes the power controller sees no power-down.

### Power-down sequence

The power controller at `0x0305_0000` has two dwords per hart `h`, at
`16 * h`. Writes of less than a dword are ignored.

| Register | Offset | Content |
|---|---|---|
| `CTRL` | `16 * h` | Bit 0 `REQ`: power the hart down at its next WFI. Bits 7:1, the wake sources that end the power-down: 1 a start, 2 the machine interrupt file, 3 the supervisor and guest files, 4 MTIP, 5 MSIP, 6 an external interrupt line (MEIP or SEIP), 7 a debugger halt request. A write also clears `DOWN`. |
| `STATUS` | `16 * h + 8` | Bits 1:0 the state (0 on, 1 flushing, 2 off, 3 powering up); bit 2 `DOWN`, the hart went off since `CTRL` was last written. Writing 1 starts the hart. |

With `REQ` set, the hart's sequence starts when the core waits in a WFI:

1. The L1 D-cache writes back its dirty lines and leaves the coherence
   domain. The other harts keep running.
2. If the core still waits in the WFI, the domain is held in reset, its SRAM
   arrays are erased and its clock stops (state off). If the core has left
   the WFI, the hart stays on and `REQ` falls.
3. An allowed wake source powers the domain up. The core starts at
   `RESET_PC` from its reset state, and `REQ` falls.

A wake source that is already present at the end of the flush does not cancel
the power-down: the hart goes off and comes back at once. The output
`o_pwr_off` (one bit per hart) is high while a hart is off or powering up. The
Debug Module reports a hart that is off as unavailable.

Everything in the core is lost, including `stimecmp` (Sstc) and the
reservation. The CLINT's `mtimecmp` and `msip` and the interrupt files are
kept. Firmware that suspends a hart moves its next timer event from
`stimecmp` to `mtimecmp` and allows MTIP as a wake source.

### Firmware and Linux

The Linux boots use an OpenSBI HSM driver for the power controller
(`test/linux/patches/opensbi-heliodor-hsm.patch`, compatible
`heliodor,pwr-ctrl`). It implements:

- `hart_start` by writing 1 to the hart's `STATUS`.
- `hart_stop` by a power-down that only a start ends.
- The non-retentive `hart_suspend` (`0x80000000`) by a power-down that the
  timer, the software interrupt, the interrupt files and the external lines
  end.

A hart that comes back enters OpenSBI's warm boot through the ROM pre-stage.
With Smepmp, machine mode needs a PMP region for the controller's page; the
driver adds it to OpenSBI's root domain. In the device tree, the cpus carry a
non-retentive `riscv,idle-state`, which Linux's cpuidle driver
(`CONFIG_RISCV_SBI_CPUIDLE`) enters when the next timer is far enough away.

## I/O path {#io-path}

The I/O path carries DMA into DRAM: the bursts of the [I/O slave
port](#io-slave-port) and of the [DMA engine](#dma-engine), and the
[IOMMU](#iommu)'s own reads and writes of its tables and queues. The IOMMU
translates the bursts of the two masters. Then `io_axi_slv` splits each burst
into line operations and runs them on the `IO_SLOTS` I/O slots of the memory
controller, coherent with the caches of the harts:

- A read of a line that a hart holds modified recalls the line first; otherwise
  the data comes from the L2 or from DRAM. The I/O side has no cache, so a read
  installs nothing and adds no sharer to the directory.
- A write, with byte strobes, waits until no hart owns the line, invalidates
  every cached copy, merges into the L2 on a hit, and reaches DRAM through the
  write buffer. It completes when the write buffer takes it.
- I/O writes take the memory write channel as one seat in the rotation with the
  harts, so neither side can starve the other.

Reads and writes of the I/O path to one line keep their order: writes to a line
reach memory in `AW` order, and reads of a line take their data in `AR` order.

### DMA engine {#dma-engine}

`dma_engine` has two channels that run linked lists of descriptors. It is built
to load the I/O path and measure it: copies, fills, strided and random line
traffic, with byte, cycle and latency counters. Its registers are a supervisor
page at `0x1001_0000` and a machine page at `0x1001_1000`, which firmware hides
from supervisor mode with PMP. Channel `c`'s registers are at `0x100 * c` in
each page. Every register is 64 bits wide with byte strobes; reserved offsets
read zero.

| Page, offset | Name | Access | Meaning |
|---|---|---|---|
| S `0x00` | `CTRL` | RW | [0] START (write 1 while idle: clears `STATUS` and the counters and runs the list at `DESC`; reads 0), [1] IE (wire interrupt), [2] MSIE (MSI when the channel stops) |
| S `0x08` | `STATUS` | R/W1C | [0] BUSY, [1] DONE, [2] ERR, [5:4] the AXI response of the error, [10:8] where it occurred: 0 descriptor fetch, 1 read, 2 write, 3 MSI, 4 malformed descriptor |
| S `0x10` | `DESC` | RW | The first descriptor (64-byte aligned); while busy, the current one |
| S `0x18` | `MAXOUT` | RW | Requests in flight, 1 to `IO_SLOTS` (0 counts as 1); resets to `IO_SLOTS` |
| S `0x20`, `0x28` | `MSIADDR`, `MSIDATA` | RW | Address and data (bits 31:0) of the MSI |
| S `0x30` | `ERRADDR` | R | The address of the access that failed |
| S `0x40` | `BYTES` | R | Bytes moved |
| S `0x48` | `CYCLES` | R | Cycles busy |
| S `0x50` | `REQS` | R | Requests completed |
| S `0x58`, `0x60` | `LATSUM`, `LATMAX` | R | Sum and maximum of the request latencies, from the first address handshake to the last response |
| S `0x68` | `XWAIT` | R | Cycles the channel's bursts waited for the IOMMU to walk |
| M `0x00` | `DEVID` | RW | Device ID (`DID_W` bits; resets to the channel number) |
| M `0x08` | `PASID` | RW | [7:0] PASID, [8] PV |

`DEVID` and `PASID` travel in `AxUSER`, so one channel can stand for several
devices when the IOMMU is tested.

A descriptor is one 64-byte line of eight dwords: `NEXT` (0 ends the list),
`CTRL`, `SRC`, `DST`, `LEN`, `STRIDE`, `PATTERN` and `SEED`. `CTRL` holds the
operation in bits 1:0, `DIR` in bit 4, log2 of `ELEM / 8` in bits 9:8 (`ELEM` is
8 to 64 bytes), `WIN` in bits 21:16 and `COUNT` in bits 63:32.

| Operation | Effect |
|---|---|
| 0, copy | `LEN` bytes from `SRC` to `DST` (all three multiples of 8) |
| 1, fill | `LEN` bytes of `PATTERN` at `DST` |
| 2, stride | `COUNT` elements of `ELEM` bytes; `DIR` 0 reads at a stride of `STRIDE` and writes contiguously, `DIR` 1 the other way round |
| 3, random | `COUNT` line accesses at lines that a 32-bit LFSR (seeded by `SEED`) picks in a window of 2^`WIN` lines: reads from `SRC` with the data dropped (`DIR` 0), or writes of `PATTERN` to `DST` (`DIR` 1) |

A request is one burst inside a line (a copy's read and write are cut at the line
boundaries of both sides). A channel issues and completes its requests in order,
with up to `MAXOUT` in flight. It stops at the end of the list or at the first
error response; then, with MSIE, it writes `MSIDATA` to `MSIADDR` after every
earlier write has completed, and sets DONE or ERR. The wire interrupt, level
`IE && (DONE || ERR)`, is source 12 for channel 0 and 13 for channel 1.

### IOMMU {#iommu}

`iommu` implements the RISC-V IOMMU specification 1.0 with its registers at
`0x0301_0000`, the address QEMU's `virt` machine uses. `capabilities` reads
`0x0000_0068_5042_0210`: Sv39 and Sv39x4, MSI page tables in flat mode,
8-bit PASIDs (PD8), the hardware performance monitor, wire-signaled interrupts
and a 40-bit physical address. It does not implement Sv48 or larger, MRIF-mode
MSI page tables, ATS and page requests, hardware A/D updates (a leaf PTE needs A,
and D for a write, or the walk faults), or big-endian structures. Svnapot 64 KiB
pages work in both stages.

`ddtp` resets to Bare, so the IOMMU passes every burst through untranslated
until software sets it up: software that knows nothing about it can use DMA. The
three interrupt wires (`icvec` vectors 0 to 2) are sources 14 to 16; `icvec`
resets to 0, 1 and 2 for the command queue, the fault queue and the performance
monitor.

The IOMMU translates one burst at a time, round robin between reads and writes;
a burst does not cross 4 KiB, so a burst needs one translation. It caches device
contexts (4 entries) and process contexts (4 entries), translations in the IOTLB
(`IOTLB_N` entries, each of the smaller page size of the two stages), non-leaf
PTEs of both stages in a page walk cache (8 entries), and G-stage translations in
a G-stage TLB (8 entries). When every lookup hits, a burst passes in one cycle. A
miss walks the tables with one walker while later bursts wait; a first-stage miss
on the first line of a page also prefetches the next page's translation. A burst
that faults gets SLVERR on every beat, after the fault record is written.

Commands: `IOTINVAL.VMA`, `IOTINVAL.GVMA` (the address is ignored: the whole
GSCID is invalidated), `IODIR.INVAL_DDT`, `IODIR.INVAL_PDT` and `IOFENCE.C` with
AV, WSI, PR and PW; any other command is illegal. Every request is treated as an
untranslated, unprivileged (user) request. The performance monitor counts events
1, 4, 5, 6, 7 and 8 of the specification with its ID filters, and three custom
cycle events without filters: 16384 (the walker reads a page table), 16385 (it
reads the DDT or a PDT) and 16386 (a burst waits while another is translated).

Linux 7.1 drives the IOMMU with its `riscv-iommu` driver, and the DMA engine
with the driver in `test/linux/drivers/heliodor-dma.c`; see
[Running Linux](running-linux.md).

## Firmware requirements {#firmware-requirements}

Every hart comes out of reset in machine mode at `RESET_PC` with the machine
CSRs at their reset values. Several of those values are restrictive, so firmware
that hands control to supervisor mode has to set up the following first.
OpenSBI v1.9 (generic platform) does all of it from the device tree, with the
short ROM pre-stage `test/linux/fw/opensbi_prestage.S` for Smrnmi (see
[Running Linux](running-linux.md)). `test/hv/hvfw.S`, the firmware of the
hypervisor boot, is a minimal hand-written example.

| What | Why |
|---|---|
| PMP: at least one entry that covers the memory supervisor software uses | A supervisor or user access that matches no PMP entry faults, and `pmpcfg` resets to 0. Program it on every hart, including a hart that is restarted later. `hvfw.S` writes `pmpaddr0 = -1` and `pmpcfg0 = 0x1f` (NAPOT, read, write, execute: the whole address space). Machine mode is not affected. |
| `mstateen0` | It resets to 0. Bit 63 (`SE0`) and bit 62 (`ENVCFG`) have to be set for supervisor mode to reach `senvcfg`, and for a hypervisor to reach `henvcfg`. With `AIA`, set bit 60 (`CSRIND`), bit 59 (`AIA`) and bit 58 (`IMSIC`) as well, so that supervisor mode reaches `siselect`/`sireg`, `stopi` and `stopei`; a hypervisor that gives a guest an interrupt file sets the same bits in `hstateen0`. |
| APLIC delegation (`AIA`) | Every source starts in the machine domain, inactive. To hand the sources to a supervisor-mode operating system, write `sourcecfg[i] = 0x400` (`D` = 1) in the machine domain for each source `i`; OpenSBI does this from the `riscv,delegation` property of the machine-domain node in the device tree. The MSI addresses need no setup. |
| `menvcfg` | It resets to 0, which leaves `Sstc` (`STCE`, bit 63), `Svpbmt` (`PBMTE`, bit 62) and `Svadu` (`ADUE`, bit 61) off. `CBZE` (bit 7), `CBCFE` (bit 6) and `CBIE` (bits 5:4) enable `cbo.zero`, `cbo.clean` and `cbo.inval` below machine mode. Set only what the supervisor software uses: with `STCE` set, `mip.STIP` is driven by `stimecmp` and no longer by the firmware's SBI timer. |
| `mcounteren` | Set the bits for the counters (`cycle`, `time`, `instret`) that supervisor software reads. |
| Trap delegation | `medeleg` and `mideleg` select which traps go to supervisor mode. |
| Smrnmi (`RNMI_EN`) | Clear `mstatus.MDT` (bit 42) and set `mnstatus.NMIE` (CSR `0x744`, bit 3) on every hart before anything can trap: until then no interrupt is taken and a trap into machine mode does not reach `mtvec`. Put an RNMI handler at `RNMI_IRQ_VEC` and one at `RNMI_EXC_VEC`; the ROM pre-stage does all of this before it jumps to OpenSBI. |
| Power-down | A hart that comes back from a power-down starts at `RESET_PC` in its reset state, as at a cold boot. Tell the two apart (OpenSBI's cold-boot lottery has already been won) and set up the hart again, including everything in this table. |

The `time` CSR reads the CLINT `mtime`; see
[Time and interrupts](#time-and-interrupts). The device trees
`test/linux/dts/linux_n*.dts` describe the `AIA` platform to OpenSBI and
Linux 7.1: the IMSIC machine and supervisor files (`riscv,imsics`; the
supervisor files have 255 identities and one guest index bit) and the APLIC
machine domain, which delegates every source to the supervisor domain
(`riscv,aplic`). OpenSBI disables the machine-level nodes before it passes the
device tree to Linux.

## Instantiating the SoC

A minimal instance, with a 4-hart W2 SoC, the default `AIA` interrupt
architecture and I/O path, no external MMIO devices, nothing on the I/O slave
port, and the observation outputs left open:

```veryl
inst u_soc: heliodor_soc_smp #(
    N_HARTS    : 4                                ,
    CORE       : soc_pkg::CoreSel::W2             ,
    PMA_N      : tb_platform_pkg::MAP_LINUX_N     ,
    PMA_REGIONS: tb_platform_pkg::MAP_LINUX       ,
) (
    clk                               ,
    rst                               ,
    o_axi_arvalid  : axi_arvalid      ,
    i_axi_arready  : axi_arready      ,
    // ... the other AXI4 signals ...
    o_axi_err      : axi_err          ,
    // the external MMIO port and the I/O slave port: unconnected
    o_uart_tx_valid: uart_tx_valid    ,
    o_uart_tx_data : uart_tx_data     ,
    i_ext_irq_src  : ext_irq          ,
    i_dm_rst       : rst              ,
    i_dm_psel      : 1'b0             ,
    i_dm_penable   : 1'b0             ,
    i_dm_pwrite    : 1'b0             ,
    i_dm_paddr     : 9'd0             ,
    i_dm_pwdata    : 32'd0            ,
    i_dm_pstrb     : 4'd0             ,
    i_dm_pprot     : 3'd0             ,
    o_dm_pready    : _                ,
    o_dm_prdata    : _                ,
    o_dm_pslverr   : _                ,
    // observation outputs: _
);
```

`tb/boot_soc_harness.veryl` is a complete, working integration: the SoC with an
AXI4 slave model holding DRAM and ROM and a slave model on the external MMIO
port, used by the Linux boot tests. Its defaults for `IRQ_ARCH` (`PLIC`), the
PMA table (`MAP_BOOT`) and `RNMI_EN` (off) are those of the bare-metal tests
that use it; the Linux boots set `AIA`, their PMA table and `RNMI_EN`. It builds
the SoC's default I/O path and can drive the I/O slave port with a scripted
master (`IO_SCRIPT`) or with random background traffic (`IO_LOAD`, see
[Verification](verification.md#long-tests)).
`tb/gdb_soc_harness.veryl` is the same with the debug port brought out. The
generated SystemVerilog uses the project prefix: the module is
`heliodor_soc_smp`, and its package of constants is `heliodor_soc_pkg`.

## Debug {#debug}

The Debug Module implements Debug Specification 1.0: halt and resume, single
step, Access Register commands for GPRs, FPRs and CSRs, the program buffer,
System Bus Access, `ndmreset` and `hartreset`, and halt and resume groups. One
Debug Module serves all harts. There is no JTAG in the design: the debug
interface is an APB4 slave port, and a JTAG Debug Transport Module is the
integrator's to add.

### The APB port

- `paddr[8:2]` is the DMI address (0x00 to 0x7F); `paddr[1:0]` is ignored.
- Every transfer takes one wait state: `pready` is 0 in the first access cycle
  and 1 in the second.
- A write whose `pstrb` is not `4'hF` is dropped and answers `pslverr = 1`.
- A DMI address that does not exist reads 0, and writes to it are dropped.
- `i_dm_rst` resets the Debug Module and the APB logic. Pulse it at power-on only:
  `ndmreset` and `hartreset` do not reset it.
- `pprot` is ignored.
- Clock-domain crossing, `psel` generation and the JTAG DTM are outside the SoC.

When no debugger is attached, tie `i_dm_psel`, `i_dm_penable` and `i_dm_pwrite`
to 0. With the port idle, the SoC behaves exactly as if there were no Debug
Module.

### Connecting OpenOCD and GDB in simulation

The repository has a reference JTAG DTM and a remote-bitbang server for
Verilator: `sim/verilator/jtag_dtm.sv`, `sim/verilator/rbb_dpi.c`, and the
wrapper `sim/verilator/tb_soc_dm.sv`. The DTM has IDCODE `0x10000a03`, a 5-bit
instruction register, `dtmcs` version 1 with 7 address bits, and runs at most at
half the clock frequency. These files are testbench code, not part of the design.

Build the simulator for a 1-hart W2 SoC, then start it and connect OpenOCD:

```bash
source toolchain/env.sh
veryl build
verilator --binary --top-module tb_soc_dm -f heliodor.f \
          sim/verilator/jtag_dtm.sv sim/verilator/tb_soc_dm.sv sim/verilator/rbb_dpi.c \
          --timing -Wno-fatal -O1 -j 4 -GN_HARTS=1 -GW4=0 \
          --Mdir sim/verilator/build_dm_w2_n1 -o tb_soc_dm
sim/verilator/build_dm_w2_n1/tb_soc_dm     # prints the remote-bitbang port
```

The wrapper's parameters are `N_HARTS`, `W4` (0 for the W2 core, 1 for W4) and
`AXI_SEL` (the AXI slave timing of the testbench). It prints
`Listening for remote bitbang connection on port N.`; the run ends when the
debugger quits.

In a second shell, start OpenOCD with the configuration in
`test/debug/openocd/` (`heliodor-1.cfg` for one hart, `heliodor-4.cfg` for four).
The configuration reads its settings from environment variables:

```bash
source toolchain/env.sh      # openocd and riscv64-unknown-elf-gdb come from `toolchain/fetch.sh debug`
REMOTE_BITBANG_HOST=localhost REMOTE_BITBANG_PORT=<port> \
WORK_AREA=0x80000000 USE_FREERTOS=0 HELIODOR_CMD_TIMEOUT=300 \
openocd -f test/debug/openocd/heliodor-1.cfg
```

Then connect GDB to OpenOCD's GDB port (3333 by default):

```bash
riscv64-unknown-elf-gdb -ex 'target extended-remote :3333'
```

The simulator is slow, so the OpenOCD command timeout is long.

`test/debug/run_ocd.sh <build_dir> <cfg> <script.tcl> <pass_marker>` starts the
simulator and OpenOCD, runs a Tcl script, and stops both, which is the quickest
way to run a scripted check. `test/debug/run_gg.sh` runs the RISC-V debug test
suite (`gdbserver.py`) against the simulator.

### Debug memory

The Debug Module executes abstract commands by placing instructions in debug
memory and letting the halted hart run them. Debug memory is two 4 KiB regions at
`DM_BASE` (code: the debug ROM, command words and the program buffer) and
`DM_BASE + 0x1000` (data and per-hart flags). It is visible only in Debug Mode;
anywhere else it raises an access fault. Your PMA table must map both regions
with target `DEBUG` (see [Memory map and PMA](#memory-map-and-pma)).

### Reset

`ndmreset` resets everything except the Debug Module and the APB logic. It waits
for the AXI port to go idle before it takes effect. `hartreset` resets one hart's
core domain after the hart has quiesced; its L1 data cache is a coherence agent
and keeps its contents.
