//! A sparse DRAM array for the harnesses' AXI4 slave model: the model keeps
//! the protocol and its timing, this holds the bytes. Pages are allocated on
//! the first write, so a large DRAM costs only what is written, and an ELF
//! image is loaded at its physical addresses without a hex conversion.

use std::collections::HashMap;
use std::io::Read;

use veryl_component::*;

const PAGE_DW: u64 = 512;

/// Dword-addressed storage of the DRAM: index 0 is the dword at BASE.
#[derive(Default)]
struct Store {
    pages: HashMap<u64, Box<[u64; PAGE_DW as usize]>>,
}

impl Store {
    fn read(&self, idx: u64) -> u64 {
        self.pages
            .get(&(idx / PAGE_DW))
            .map_or(0, |p| p[(idx % PAGE_DW) as usize])
    }

    fn write(&mut self, idx: u64, data: u64, strb: u64) {
        let mask = (0..8)
            .filter(|b| strb >> b & 1 != 0)
            .fold(0u64, |m, b| m | 0xff << (8 * b));
        let p = self
            .pages
            .entry(idx / PAGE_DW)
            .or_insert_with(|| Box::new([0; PAGE_DW as usize]));
        let w = &mut p[(idx % PAGE_DW) as usize];
        *w = *w & !mask | data & mask;
    }

    fn write_bytes(&mut self, off: u64, bytes: &[u8]) {
        for (i, &b) in bytes.iter().enumerate() {
            let a = off + i as u64;
            self.write(a / 8, (b as u64) << (8 * (a % 8)), 1 << (a % 8));
        }
    }
}

fn le(b: &[u8], off: usize, n: usize) -> Result<u64> {
    let s = b.get(off..off + n).ok_or_else(|| anyhow!("ELF truncated at {off}"))?;
    Ok(s.iter().rev().fold(0, |v, &x| v << 8 | x as u64))
}

/// Copies the PT_LOAD segments of a little-endian ELF64 to their p_paddr.
fn load_elf(store: &mut Store, base: u64, elf: &[u8]) -> Result<()> {
    if elf.get(0..6) != Some(b"\x7fELF\x02\x01".as_slice()) {
        bail!("not a little-endian ELF64");
    }
    let phoff = le(elf, 0x20, 8)? as usize;
    let phentsize = le(elf, 0x36, 2)? as usize;
    let phnum = le(elf, 0x38, 2)? as usize;
    for i in 0..phnum {
        let ph = phoff + i * phentsize;
        if le(elf, ph, 4)? != 1 {
            continue;
        }
        let offset = le(elf, ph + 0x08, 8)? as usize;
        let paddr = le(elf, ph + 0x18, 8)?;
        let filesz = le(elf, ph + 0x20, 8)? as usize;
        if filesz == 0 {
            continue;
        }
        if paddr < base {
            bail!("segment at {paddr:#x} is below the DRAM base {base:#x}");
        }
        let data = elf
            .get(offset..offset + filesz)
            .ok_or_else(|| anyhow!("segment at {paddr:#x} runs past the file"))?;
        store.write_bytes(paddr - base, data);
    }
    Ok(())
}

/// The bytes behind axi4_slave_model with MEM_COMP: a read shows on rdata
/// after the edge (and holds until the next read), a write merges its data
/// under its strobes at the edge, after the read.
#[derive(Component)]
#[component(kind = clocked, requires(file))]
struct Dram {
    clk: ClockPort,
    /// axi4_tb_pkg::MemReq.
    req: InputPort,
    rdata: OutputPort,
    /// PA of dword 0.
    #[param(name = "BASE")]
    base: u64,
    /// ELF image loaded at its segments' physical addresses.
    #[param(name = "ELF")]
    elf: Option<String>,
    #[state]
    store: Store,
    buf: Vec<u64>,
}

/// Bits [lo, lo + n) of a little-endian word vector, n <= 64.
fn bits(w: &[u64], lo: u32, n: u32) -> u64 {
    let (i, s) = ((lo / 64) as usize, lo % 64);
    let mut v = w[i] >> s;
    if s + n > 64 {
        v |= w[i + 1] << (64 - s);
    }
    if n < 64 { v & ((1 << n) - 1) } else { v }
}

/// MemReq, first field in the top bits: rd_en, rd_idx, wr_en, wr_idx,
/// wr_data, wr_strb.
const REQ_W: u32 = 1 + 64 + 1 + 64 + 64 + 8;

#[component_impl]
impl Dram {
    fn on_init(&mut self, ctx: &mut SimCtx) -> Result<()> {
        if let Some(path) = self.elf.clone().filter(|p| !p.is_empty()) {
            let mut buf = Vec::new();
            ctx.open(&path)?.read_to_end(&mut buf)?;
            load_elf(&mut self.store, self.base, &buf).map_err(|e| anyhow!("{path}: {e}"))?;
            ctx.log(format!("dram: {path}: {} pages", self.store.pages.len()));
        }
        if self.req.width() != REQ_W {
            bail!("req is {} bits, MemReq here is {REQ_W}", self.req.width());
        }
        self.buf = vec![0; REQ_W.div_ceil(64) as usize];
        Ok(())
    }

    fn on_clock(&mut self, ctx: &mut SimCtx) -> Result<()> {
        if !ctx.fired(self.clk) {
            return Ok(());
        }
        ctx.read_words(self.req, &mut self.buf);
        let w = &self.buf;
        if bits(w, 201, 1) != 0 {
            let v = self.store.read(bits(w, 137, 64));
            ctx.write_u64(self.rdata, v);
        }
        if bits(w, 136, 1) != 0 {
            self.store.write(bits(w, 72, 64), bits(w, 8, 64), bits(w, 0, 8));
        }
        Ok(())
    }
}

veryl_component_export!("dram" => Dram);
