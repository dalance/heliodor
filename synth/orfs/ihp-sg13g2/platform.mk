# IHP SG13G2 settings of config.mk.
export ADDITIONAL_GDS       += $(wildcard $(MACROS)/gds/*.gds)
export ADDITIONAL_TYP_LIBS  += $(wildcard $(MACROS)/lib/*_typ_*.lib)
export ADDITIONAL_SLOW_LIBS += $(wildcard $(MACROS)/lib/*_slow_*.lib)
export ADDITIONAL_FAST_LIBS += $(wildcard $(MACROS)/lib/*_fast_*.lib)

# ns
export HELIODOR_CLOCK_PERIOD = 30.0

export GLOBAL_CONNECT_TCL = $(HELIODOR_STAGE)/global_connect.tcl
export PDN_TCL            = $(HELIODOR_STAGE)/pdn.tcl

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
# All signal pins sit on one long side, so the vertical halo sets the channel
# those pins escape through.
# A gap between macros must take a TopMetal1 power stripe (75.6 um pitch),
# or the rows in it stay unpowered.
export MACRO_PLACEMENT_TCL = $(HELIODOR_STAGE)/macro_place.tcl
export HELIODOR_SRAM_GAP   = 160
export HELIODOR_SRAM_HALO  = 40 60
export PRE_IO_PLACEMENT_TCL = $(HELIODOR_STAGE)/io_place.tcl
export HELIODOR_IO_REACH    = 1000 100
