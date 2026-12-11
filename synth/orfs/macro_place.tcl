# Place the SRAM macros along the core edges, each with its pin edge (the
# bottom in R0) facing the core or a gap open to it:
#
#   top     the icache arrays in strips, pins down
#   left    the instruction-side second-level TLB and the BTB in columns, pins
#           down into the gap below each macro
#   bottom  the direction predictor in strips from the left corner, pins up
#   right   the data-side second-level TLB and the dcache in columns
#
# The front end's macros so line the top and the left, and the data side
# keeps the right side for the back end. Each group takes as few strips or
# columns as fit its edge.
#
# Macros in a strip abut. Strips, columns and the macros in a column keep
# HELIODOR_SRAM_GAP (um) apart, wide enough for a TopMetal1 power stripe.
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
        if {[string match RM_IHPSG13_* [[$inst getMaster] getName]]
            && [string match $pattern [$inst getName]]} {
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
proc put {inst x y orient} {
    global placed
    $inst setOrient $orient
    $inst setLocation $x $y
    set bb [$inst getBBox]
    $inst setLocation [expr {2 * $x - [$bb xMin]}] [expr {2 * $y - [$bb yMin]}]
    $inst setPlacementStatus FIRM
    incr placed
}

# A row of macros abutting along x, from lo or centered between lo and hi.
# align is "bottom" or "top": the strip edge at y that every macro touches.
# The seams between the macros are narrower than a site; the layers the
# macros block are blocked there too.
proc strip {insts lo hi at y align orient} {
    global sw cx0
    set len [sum $insts w]
    if {$len + [llength $insts] * $sw > $hi - $lo} {
        error "macro strip of [llength $insts] needs [expr {$len / 1000.0}] um, has [expr {($hi - $lo) / 1000.0}]"
    }
    set x [snap [expr {$at eq "center" ? $lo + ($hi - $lo - $len) / 2 : $lo}] $cx0 $sw 1]
    foreach i $insts {
        set yy [expr {$align eq "bottom" ? $y : $y - [h $i]}]
        put $i $x $yy $orient
        set x [snap [expr {$x + [w $i]}] $cx0 $sw 1]
    }
    set tech [ord::get_db_tech]
    foreach a [lrange $insts 0 end-1] b [lrange $insts 1 end] {
        set ba [$a getBBox]
        set bb [$b getBBox]
        set y0 [expr {max([$ba yMin], [$bb yMin])}]
        set y1 [expr {min([$ba yMax], [$bb yMax])}]
        if {[$ba xMax] >= [$bb xMin]} continue
        foreach l {Metal1 Metal2 Metal3 Metal4} {
            odb::dbObstruction_create [ord::get_db_block] [$tech findLayer $l] \
                [$ba xMax] $y0 [$bb xMin] $y1
        }
    }
}

# A column of macros stacked along y with gap between them, centered
# between lo and hi, off by d from the left or the right core edge.
proc column {insts lo hi side d} {
    global gap rh cy0 cx0 cx1 sw
    set y [snap [expr {$lo + ($hi - $lo - [clen $insts]) / 2}] $cy0 $rh 1]
    foreach i $insts {
        set x [expr {$side eq "left" ? [snap [expr {$cx0 + $d}] $cx0 $sw 1]
                                     : [snap [expr {$cx1 - $d - [w $i]}] $cx0 $sw -1]}]
        put $i $x $y R0
        set y [snap [expr {$y + [h $i] + $gap}] $cy0 $rh 1]
    }
}
proc clen {insts} {
    global gap rh
    expr {[sum $insts h] + ([llength $insts] - 1) * ($gap + $rh)}
}

# insts in order, cut into n runs of about equal size f.
proc cut {insts n f} {
    set total [sum $insts $f]
    set runs {}
    set run {}
    set acc 0
    foreach i $insts {
        if {[llength $run] && [llength $runs] < $n - 1
            && $acc + [$f $i] / 2.0 > $total * ([llength $runs] + 1) / double($n)} {
            lappend runs $run
            set run {}
        }
        lappend run $i
        incr acc [$f $i]
    }
    lappend runs $run
}

# The fewest strips that fit insts across the core; returns them.
proc strips {insts} {
    global sw cx0 cx1
    for {set n 1} {$n <= [llength $insts]} {incr n} {
        set runs [cut $insts $n w]
        set ok 1
        foreach r $runs {
            if {[sum $r w] + [llength $r] * $sw > $cx1 - $cx0} { set ok 0 }
        }
        if {$ok} { return $runs }
    }
}

# The fewest columns that fit insts between lo and hi; places them.
proc columns {insts lo hi side} {
    global gap
    for {set n 1} {$n <= [llength $insts]} {incr n} {
        set runs [cut $insts $n h]
        if {[tcl::mathfunc::max {*}[lmap r $runs { clen $r }]] <= $hi - $lo} break
    }
    if {$n > [llength $insts]} {
        error "no room for [llength $insts] macros between [expr {$lo / 1000.0}] and [expr {$hi / 1000.0}] um"
    }
    set d 0
    foreach r $runs {
        column $r $lo $hi $side $d
        incr d [expr {[maxof $r w] + $gap}]
    }
}

set ic  [srams *u_ic/u_array*]
set dir [srams *u_bpu/u_dir*]
set btb [srams *u_bpu/u_btb*]
set dc  [srams *u_dc/u_data*]
set itlb [srams *u_iptw/*]
set dtlb [srams *u_dptw/*]

set y $cy1
foreach r [strips $ic] {
    strip $r $cx0 $cx1 center $y top R0
    set y [expr {$y - [maxof $r h] - $gap}]
}
set hi $y
set y $cy0
foreach r [strips $dir] {
    strip $r $cx0 $cx1 start $y bottom MX
    set y [expr {$y + [maxof $r h] + $gap}]
}
set lo $y

columns [concat $itlb $btb] $lo $hi left
columns [concat $dtlb $dc]  $lo $hi right

set all [llength [srams *]]
if {$placed != $all} {
    error "placed $placed of $all SRAM macros"
}
puts "Placed $placed SRAM macros by hand"
