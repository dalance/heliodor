# Give every SRAM macro its own halo, which the macro placer keeps clear of
# other macros and the placer keeps cells off.
set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
lassign $::env(HELIODOR_SRAM_HALO) hx hy
set hx [expr {round($hx * $dbu)}]
set hy [expr {round($hy * $dbu)}]
foreach inst [[ord::get_db_block] getInsts] {
    if {[[$inst getMaster] isBlock]} {
        odb::dbBox_create $inst $hx $hy $hx $hy
    }
}
