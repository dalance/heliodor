# Place the SRAM macros in columns along the left and right core edges: the
# front end's on the left, the data side's on the right.
#
# A macro blocks M1-4 only and has its pins on one side edge in M4, so the
# macros in a column abut, every column turns its pins to the core, and the
# columns keep HELIODOR_SRAM_GAP (um) apart for the pins to escape through.
# The wires climb to M5 and up there and cross the columns, so the macros
# that work with the core logic most go nearest to it.
set block [ord::get_db_block]
set dbu   [[ord::get_db_tech] getDbUnitsPerMicron]
set core  [$block getCoreArea]
set cx0   [$core xMin]
set cy0   [$core yMin]
set cx1   [$core xMax]
set cy1   [$core yMax]
set site  [[lindex [$block getRows] 0] getSite]
set sw    [$site getWidth]
set rh    [$site getHeight]
set gap   [expr {round($::env(HELIODOR_SRAM_GAP) * $dbu)}]

proc srams {pattern} {
    set block [ord::get_db_block]
    set names {}
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] isBlock] && [string match $pattern [$inst getName]]} {
            lappend names [$inst getName]
        }
    }
    lmap n [lsort -dictionary $names] { $block findInst $n }
}

proc w {inst} { [$inst getMaster] getWidth }
proc h {inst} { [$inst getMaster] getHeight }
proc sum {insts f} {
    set s 0
    foreach i $insts { incr s [$f $i] }
    return $s
}
proc maxof {insts f} {
    set m 0
    foreach i $insts { set m [expr {max($m, [$f $i])}] }
    return $m
}
proc snap {v o p dir} {
    set k [expr {double($v - $o) / $p}]
    expr {$o + $p * int($dir > 0 ? ceil($k) : floor($k))}
}

set placed 0
# Place a macro with its lower left at x y, then move it onto the tracks
# toward dir.
proc put {inst x y orient dir} {
    global placed
    $inst setOrient $orient
    $inst setLocation $x $y
    set bb [$inst getBBox]
    $inst setLocation [expr {2 * $x - [$bb xMin]}] [expr {2 * $y - [$bb yMin]}]
    ontrack $inst $dir
    $inst setPlacementStatus FIRM
    incr placed
}

# Move a placed macro up, and toward dir in x, until its pins are centered on
# the M4 tracks they leave on and the M5 tracks their vias rise on; off the
# tracks the router cannot reach them. All the pins share one track phase.
proc ontrack {inst dir} {
    set block [ord::get_db_block]
    set tech  [ord::get_db_tech]
    lassign [[$block findTrackGrid [$tech findLayer M4]] getGridPatternY 0] oy n py
    lassign [[$block findTrackGrid [$tech findLayer M5]] getGridPatternX 0] ox n px
    foreach it [$inst getITerms] {
        if {[[$it getMTerm] getSigType] eq "SIGNAL"} break
    }
    set b  [$it getBBox]
    set cx [expr {([$b xMin] + [$b xMax]) / 2}]
    set cy [expr {([$b yMin] + [$b yMax]) / 2}]
    set dy [expr {($py - ($cy - $oy) % $py) % $py}]
    set dx [expr {$dir > 0 ? ($px - ($cx - $ox) % $px) % $px : -(($cx - $ox) % $px)}]
    lassign [$inst getLocation] x y
    $inst setLocation [expr {$x + $dx}] [expr {$y + $dy}]
}

# The tracks set the macros a fraction of a track apart; the layers the
# macros block are blocked in the seams too.
proc seal {a b} {
    set tech [ord::get_db_tech]
    set ba [$a getBBox]
    set bb [$b getBBox]
    if {[$ba yMax] >= [$bb yMin]} return
    set x0 [expr {max([$ba xMin], [$bb xMin])}]
    set x1 [expr {min([$ba xMax], [$bb xMax])}]
    foreach l {M1 M2 M3 M4} {
        odb::dbObstruction_create [ord::get_db_block] [$tech findLayer $l] \
            $x0 [$ba yMax] $x1 [$bb yMin]
    }
}

# A column of abutting macros, centered on the core height, their pin edges
# lined up at x.
proc column {insts side x} {
    global rh cy0 cy1 cx0 sw
    set y [snap [expr {$cy0 + ($cy1 - $cy0 - [clen $insts]) / 2}] $cy0 $rh 1]
    foreach i $insts {
        if {$side eq "left"} {
            put $i [expr {$x - [w $i]}] $y MY 1
        } else {
            put $i $x $y R0 -1
        }
        set y [[$i getBBox] yMax]
    }
    foreach a [lrange $insts 0 end-1] b [lrange $insts 1 end] { seal $a $b }
}
proc clen {insts} {
    global rh
    expr {[sum $insts h] + [llength $insts] * $rh}
}

# insts in order, cut into n runs of about equal height.
proc cut {insts n} {
    set total [sum $insts h]
    set runs {}
    set run {}
    set acc 0
    foreach i $insts {
        if {[llength $run] && [llength $runs] < $n - 1
            && $acc + [h $i] / 2.0 > $total * ([llength $runs] + 1) / double($n)} {
            lappend runs $run
            set run {}
        }
        lappend run $i
        incr acc [h $i]
    }
    lappend runs $run
}

# The fewest columns that fit insts in the core height, from the core edge
# inward: the last of insts lands nearest the core logic.
proc columns {insts side} {
    global gap cy0 cy1 cx0 cx1
    for {set n 1} {$n <= [llength $insts]} {incr n} {
        set runs [cut $insts $n]
        if {[tcl::mathfunc::max {*}[lmap r $runs { clen $r }]] <= $cy1 - $cy0} break
    }
    if {$n > [llength $insts]} {
        error "no room for [llength $insts] macros on the $side"
    }
    set x [expr {$side eq "left" ? $cx0 : $cx1}]
    foreach r $runs {
        set d [maxof $r w]
        set x [expr {$side eq "left" ? $x + $d : $x - $d}]
        column $r $side $x
        set x [expr {$side eq "left" ? $x + $gap : $x - $gap}]
    }
}

columns [concat [srams *u_iptw/*] [srams *u_bpu/u_btb*] [srams *u_bpu/u_dir*] \
             [srams *u_ic/u_array*]] left
columns [concat [srams *u_dptw/*] [srams *u_dc/u_data*]] right

set all [llength [srams *]]
if {$placed != $all} {
    error "placed $placed of $all SRAM macros"
}
puts "Placed $placed SRAM macros by hand"
