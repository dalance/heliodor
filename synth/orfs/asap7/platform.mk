# ASAP7 settings of config.mk. The SRAM macros are FakeRAM2.0's
# (fakeram.py), so the timing through them is an estimate.
export ADDITIONAL_LIBS += $(wildcard $(MACROS)/lib/*.lib)

# ps
export HELIODOR_CLOCK_PERIOD = 6500

export CORE_UTILIZATION = 45
export PLACE_DENSITY    = 0.60

# The platform keeps M7-9 for the chip above the block and puts its power
# straps on M5-6, which leaves the lower layers crowded.
export PDN_TCL           = $(HELIODOR_STAGE)/pdn.tcl
export MAX_ROUTING_LAYER = M9
export FASTROUTE_TCL     = $(HELIODOR_STAGE)/fastroute.tcl
export GLOBAL_ROUTE_ARGS = -congestion_report_iter_step 5 -verbose -allow_congestion

export PRE_MACRO_PLACE_TCL  = $(HELIODOR_STAGE)/macro_halo.tcl
export MACRO_PLACEMENT_TCL  = $(HELIODOR_STAGE)/macro_place.tcl
# The halo (um, x y) keeps cells off the pin side, and the gap between the
# columns of macros is all halo, the pins' own channel. The rows stop short
# of the macros' top and bottom by the halo, clear of the power grid's own.
export HELIODOR_SRAM_GAP    = 10
export HELIODOR_SRAM_HALO   = 5 2
export PRE_IO_PLACEMENT_TCL = $(HELIODOR_STAGE)/io_place.tcl
export HELIODOR_IO_REACH    = 100 10
