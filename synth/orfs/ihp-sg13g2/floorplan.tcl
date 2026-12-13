# Dump the placement of a finished run for floorplan.py: the die, the macros,
# and the standard cell area of each core unit summed over a grid of tiles.
read_db $::env(FLOORPLAN_ODB)
set block [ord::get_db_block]
set dbu   [[ord::get_db_tech] getDbUnitsPerMicron]
set tile  [expr {$::env(FLOORPLAN_TILE) * $dbu}]
set die   [$block getDieArea]
set f     [open $::env(FLOORPLAN_OUT) w]
puts $f "die [$die xMin] [$die yMin] [$die xMax] [$die yMax] $dbu $tile"
foreach inst [$block getInsts] {
    set m [$inst getMaster]
    set b [$inst getBBox]
    if {[$m isBlock]} {
        puts $f "macro [$inst getName] [$b xMin] [$b yMin] [$b xMax] [$b yMax]"
        continue
    }
    if {[regexp -nocase {fill|decap|antenna|tap} [$m getName]]} continue
    set p [split [$inst getName] /]
    set u [expr {[llength $p] > 3 ? [lindex $p 2] : "core"}]
    set k "[expr {([$b xMin] + [$b xMax]) / 2 / $tile}] [expr {([$b yMin] + [$b yMax]) / 2 / $tile}] $u"
    dict incr area $k [expr {[$m getWidth] * [$m getHeight]}]
}
dict for {k a} $area { puts $f "cells $k $a" }
close $f
