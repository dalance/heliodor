# ORFS design config for one heliodor core on IHP SG13G2. run.sh stages the
# sources under $(HELIODOR_STAGE) and sets HELIODOR_TARGET and HELIODOR_W4.
export DESIGN_NICKNAME = heliodor_$(HELIODOR_TARGET)
export DESIGN_NAME     = syn_core
export PLATFORM        = ihp-sg13g2

export VERILOG_FILES      = $(shell cat $(HELIODOR_STAGE)/files.f)
export VERILOG_TOP_PARAMS = W4 $(HELIODOR_W4) OBS 0
export SYNTH_HDL_FRONTEND = slang
# The D-cache tag flops are updated in a loop over every set and way.
export SYNTH_SLANG_ARGS   = --unroll-limit=1000000
export SYNTH_HIERARCHICAL = 1
export SDC_FILE           = $(HELIODOR_STAGE)/constraint.sdc

MACROS = $(HELIODOR_STAGE)/macros
export ADDITIONAL_LEFS      += $(wildcard $(MACROS)/lef/*.lef)
export ADDITIONAL_GDS       += $(wildcard $(MACROS)/gds/*.gds)
export ADDITIONAL_TYP_LIBS  += $(wildcard $(MACROS)/lib/*_typ_*.lib)
export ADDITIONAL_SLOW_LIBS += $(wildcard $(MACROS)/lib/*_slow_*.lib)
export ADDITIONAL_FAST_LIBS += $(wildcard $(MACROS)/lib/*_fast_*.lib)

export GLOBAL_CONNECT_TCL = $(HELIODOR_STAGE)/global_connect.tcl
export PDN_TCL            = $(HELIODOR_STAGE)/pdn.tcl

# Any array still inferred stays flops; a large one is a missed macro. The
# largest that belong in flops are the D-cache tag copies, read in the cycle
# of their index.
export SYNTH_MEMORY_MAX_BITS = 16384

# TopMetal1 is the only vertical layer that crosses the macros freely.
export MAX_ROUTING_LAYER = TopMetal1
export FASTROUTE_TCL     = $(HELIODOR_STAGE)/fastroute.tcl
# A few wires crossing the icache strips overflow the gaps the macros leave in
# Metal4; the detailed router resolves them.
export GLOBAL_ROUTE_ARGS = -congestion_report_iter_step 5 -verbose -allow_congestion

export CORE_UTILIZATION    = 45
export PLACE_DENSITY       = 0.55
export PRE_MACRO_PLACE_TCL = $(HELIODOR_STAGE)/macro_halo.tcl
# The macros are placed by hand; the halo (um, x y) keeps cells off them.
# A gap between macros must take a TopMetal1 power stripe (75.6 um pitch),
# or the rows in it stay unpowered.
export MACRO_PLACEMENT_TCL = $(HELIODOR_STAGE)/macro_place.tcl
export HELIODOR_SRAM_GAP   = 160
export HELIODOR_SRAM_HALO  = 40 60
export PRE_IO_PLACEMENT_TCL = $(HELIODOR_STAGE)/io_place.tcl
