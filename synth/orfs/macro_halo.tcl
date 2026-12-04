# Give every SRAM macro its own halo, which the macro placer keeps clear of
# other macros. All signal pins sit on one long side, so the vertical halo
# sets the channel those pins escape through.
set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
lassign $::env(HELIODOR_SRAM_HALO) hx hy
set hx [expr {round($hx * $dbu)}]
set hy [expr {round($hy * $dbu)}]
foreach inst [[ord::get_db_block] getInsts] {
    if {[string match RM_IHPSG13_* [[$inst getMaster] getName]]} {
        odb::dbBox_create $inst $hx $hy $hx $hy
    }
}
