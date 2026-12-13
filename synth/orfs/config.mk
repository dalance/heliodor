# ORFS design config for one heliodor core. run.sh stages the sources under
# $(HELIODOR_STAGE) and sets HELIODOR_PLATFORM, HELIODOR_TARGET and
# HELIODOR_W4; the platform's own settings are in <platform>/platform.mk.
export DESIGN_NICKNAME = heliodor_$(HELIODOR_TARGET)
export DESIGN_NAME     = syn_core
export PLATFORM        = $(HELIODOR_PLATFORM)

export VERILOG_FILES      = $(shell cat $(HELIODOR_STAGE)/files.f)
export VERILOG_TOP_PARAMS = W4 $(HELIODOR_W4) OBS 0
export SYNTH_HDL_FRONTEND = slang
# The D-cache tag flops are updated in a loop over every set and way.
export SYNTH_SLANG_ARGS   = --unroll-limit=1000000
export SYNTH_HIERARCHICAL = 1
export SDC_FILE           = $(HELIODOR_STAGE)/constraint.sdc

MACROS = $(HELIODOR_STAGE)/macros
export ADDITIONAL_LEFS += $(wildcard $(MACROS)/lef/*.lef)

# Any array still inferred stays flops; a large one is a missed macro. The
# largest that belong in flops are the D-cache tag copies, read in the cycle
# of their index.
export SYNTH_MEMORY_MAX_BITS = 16384

include $(HELIODOR_STAGE)/platform.mk
