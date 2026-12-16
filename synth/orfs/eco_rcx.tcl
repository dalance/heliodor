# Parasitics of the routed design for eco.tcl, extracted in a process of its
# own: the extractor rewrites the wires of the nets it orders, and the
# detailed router reads a point with an extension after a turn as the end of
# a non-orthogonal segment and stops (DRT-1010).
source $::env(SCRIPTS_DIR)/load.tcl
load_design 5_2_route.odb
set_extraction_rules_file $::env(RCX_RULES)
extract_parasitics
write_spef $::env(HELIODOR_STAGE)/eco/pre.spef
