# The platform grid plus one for the SRAM macros: their supply pins are
# Metal4 straps under the macro's Metal1-4 blockage, so Metal5 stripes cross
# them and reach the core grid's TopMetal1 stripes.
source $::env(PLATFORM_DIR)/pdn.tcl

set srams [lsort -unique [lmap i [[ord::get_db_block] getInsts] {
    set m [[$i getMaster] getName]
    if {![string match RM_IHPSG13_* $m]} continue
    set m
}]]
if {[llength $srams] > 0} {
    define_pdn_grid -name {sram} -macro -cells $srams -voltage_domains {CORE} \
        -grid_over_boundary
    add_pdn_stripe -grid {sram} -layer {Metal5} -width {2.2} -spacing {4.0} \
        -pitch {30.0} -offset {8.0}
    add_pdn_connect -grid {sram} -layers {Metal4 Metal5}
    add_pdn_connect -grid {sram} -layers {Metal5 TopMetal1}
}
