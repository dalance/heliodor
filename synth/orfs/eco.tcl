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

# Works around a detailed router bug. The first pass splits the die into
# workers of 7 gcells. A wire that ends or drops a via on a worker boundary at
# the edge of a macro pin hands the pin to the worker across the boundary, which
# may have no access point for it and stops. Those nets are routed again from
# their guides.
proc unroute_boundary_pins {block} {
    set grid [$block getGCellGrid]
    set gx [$grid getGridX]
    set gy [$grid getGridY]
    set ox [lindex $gx 0]
    set oy [lindex $gy 0]
    set wx [expr {7 * ([lindex $gx 1] - $ox)}]
    set wy [expr {7 * ([lindex $gy 1] - $oy)}]
    set nets {}
    foreach inst [$block getInsts] {
        if {![[$inst getMaster] isBlock]} continue
        foreach it [$inst getITerms] {
            set net [$it getNet]
            if {$net eq "NULL" || [$net getSigType] ne "SIGNAL"} continue
            set wire [$net getWire]
            if {$wire eq "NULL"} continue
            set pb [$it getBBox]
            set x0 [$pb xMin]; set x1 [$pb xMax]; set y0 [$pb yMin]; set y1 [$pb yMax]
            set ex {}
            foreach x [list $x0 $x1] { if {($x - $ox) % $wx == 0} { lappend ex $x } }
            set ey {}
            foreach y [list $y0 $y1] { if {($y - $oy) % $wy == 0} { lappend ey $y } }
            if {![llength $ex] && ![llength $ey]} continue
            set dec [odb::dbWireDecoder]
            $dec begin $wire
            set last {}
            for {set op [$dec next]} {$op != $odb::dbWireDecoder_END_DECODE} {set op [$dec next]} {
                set pt {}
                if {$op == $odb::dbWireDecoder_POINT} {
                    set last [$dec getPoint]
                } elseif {$op == $odb::dbWireDecoder_POINT_EXT} {
                    lassign [$dec getPoint_ext] x y e
                    set last [list $x $y]
                    # Extension 0 is a truncated end; a wire that goes on has none.
                    if {$e == 0} { set pt $last }
                } elseif {$op == $odb::dbWireDecoder_TECH_VIA || $op == $odb::dbWireDecoder_VIA} {
                    set pt $last
                }
                if {![llength $pt]} continue
                lassign $pt x y
                if {$x < $x0 || $x > $x1 || $y < $y0 || $y > $y1} continue
                if {$x in $ex || $y in $ey} {
                    dict set nets [$net getName] $net
                    break
                }
            }
        }
    }
    dict for {name net} $nets {
        puts "Unrouting $name"
        odb::dbWire_destroy [$net getWire]
    }
    return [dict size $nets]
}
puts "Unrouted [unroute_boundary_pins $block] nets at worker boundaries"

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
