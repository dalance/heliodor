# Post-route ECO on the routed design: fix hold with extracted parasitics,
# place the new buffers around the routed cells, route only what changed,
# then repair the antennas.
source $::env(SCRIPTS_DIR)/load.tcl
load_design 5_2_route.odb
set_propagated_clock [all_clocks]
set eco $::env(HELIODOR_STAGE)/eco
set block [ord::get_db_block]

set_extraction_rules_file $::env(RCX_RULES)
extract_parasitics
write_spef $eco/pre.spef
read_spef $eco/pre.spef

# The routed cells stay where they are; only the new buffers are placed.
set locked {}
foreach inst [$block getInsts] {
    if {[$inst getPlacementStatus] eq "PLACED"} {
        $inst setPlacementStatus FIRM
        lappend locked $inst
    }
}
log_cmd global_route -start_incremental
log_cmd repair_timing -hold -hold_margin 0.1 -match_cell_footprint -verbose
log_cmd detailed_placement
foreach inst $locked { $inst setPlacementStatus PLACED }
check_placement -verbose
log_cmd global_route -end_incremental -allow_congestion

# Not before: new access points inside the incremental routing mark every net
# dirty, and the global router then drops their detailed routing.
set pa_args {}
append_env_var pa_args dbProcessNode -db_process_node 1
append_env_var pa_args VIA_IN_PIN_MIN_LAYER -via_in_pin_bottom_layer 1
append_env_var pa_args VIA_IN_PIN_MAX_LAYER -via_in_pin_top_layer 1
log_cmd pin_access {*}$pa_args

# A routed tie net to a macro pin can leave the detailed router without an
# access point for the pin; route those again from their guides.
set ties 0
foreach net [$block getNets] {
    if {[$net getWire] eq "NULL"} continue
    set macro 0
    set tie 0
    foreach it [$net getITerms] {
        set m [[$it getInst] getMaster]
        if {[$m isBlock]} { set macro 1 }
        if {[string match sg13g2_tie* [$m getName]]} { set tie 1 }
    }
    if {$macro && $tie} {
        odb::dbWire_destroy [$net getWire]
        incr ties
    }
}
puts "Unrouted $ties tie nets to macros"

# The flow's options. The access points from pin_access stay with the router
# and follow the diodes the antenna repair adds.
set drt_args [list -output_drc $eco/drc.rpt -verbose 1 -no_pin_access]
append_env_var drt_args dbProcessNode -db_process_node 1
append_env_var drt_args OR_SEED -or_seed 1
append_env_var drt_args OR_K -or_k 1
append_env_var drt_args VIA_IN_PIN_MIN_LAYER -via_in_pin_bottom_layer 1
append_env_var drt_args VIA_IN_PIN_MAX_LAYER -via_in_pin_top_layer 1
append_env_var drt_args DISABLE_VIA_GEN -disable_via_gen 0
append_env_var drt_args REPAIR_PDN_VIA_LAYER -repair_pdn_vias 1
append_env_var drt_args DETAILED_ROUTE_END_ITERATION -droute_end_iter 1
log_cmd detailed_route {*}$drt_args
for {set i 0} {$i < 4 && [check_antennas]} {incr i} {
    log_cmd repair_antennas
    log_cmd detailed_route {*}$drt_args
}
check_antennas -report_file $eco/antennas.log
write_db $eco/5_2_route.odb
