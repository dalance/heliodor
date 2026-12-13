# Keep the IO pins off the stretches of die edge that the SRAM macros line,
# where a pin's wire would have to go around them. Runs before place_pins
# and extends its arguments. HELIODOR_IO_REACH (um, reach and margin) says
# how far from the edge a macro lines it and how far past its ends the pins
# stay off.
set block  [ord::get_db_block]
set dbu    [[ord::get_db_tech] getDbUnitsPerMicron]
set die    [$block getDieArea]
lassign $::env(HELIODOR_IO_REACH) reach margin
set reach  [expr {round($reach * $dbu)}]
set margin [expr {round($margin * $dbu)}]

set spans [dict create bottom {} top {} left {} right {}]
foreach inst [$block getInsts] {
    if {![[$inst getMaster] isBlock]} continue
    set bb [$inst getBBox]
    if {[$bb yMin] - [$die yMin] < $reach} { dict lappend spans bottom [list [$bb xMin] [$bb xMax]] }
    if {[$die yMax] - [$bb yMax] < $reach} { dict lappend spans top    [list [$bb xMin] [$bb xMax]] }
    if {[$bb xMin] - [$die xMin] < $reach} { dict lappend spans left   [list [$bb yMin] [$bb yMax]] }
    if {[$die xMax] - [$bb xMax] < $reach} { dict lappend spans right  [list [$bb yMin] [$bb yMax]] }
}

set args {}
dict for {edge list} $spans {
    set end [expr {$edge in {bottom top} ? [$die xMax] : [$die yMax]}]
    set cur {}
    foreach s [lsort -integer -index 0 $list] {
        lassign $s lo hi
        set lo [expr {max(0, $lo - $margin)}]
        set hi [expr {min($end, $hi + $margin)}]
        if {$cur ne "" && $lo <= [lindex $cur 1]} {
            lset cur 1 [expr {max([lindex $cur 1], $hi)}]
        } else {
            if {$cur ne ""} { lappend args -exclude [format "%s:%d-%d" $edge {*}[lmap v $cur {expr {$v / $dbu}}]] }
            set cur [list $lo $hi]
        }
    }
    if {$cur ne ""} { lappend args -exclude [format "%s:%d-%d" $edge {*}[lmap v $cur {expr {$v / $dbu}}]] }
}
puts "IO pins kept off the macros: $args"
set ::env(PLACE_PINS_ARGS) [concat [env_var_or_empty PLACE_PINS_ARGS] $args]
