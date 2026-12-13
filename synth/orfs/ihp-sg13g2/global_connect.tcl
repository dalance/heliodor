# The platform rules plus the supply pins of the IHP SRAM macros.
source $::env(PLATFORM_DIR)/global_connect.tcl
add_global_connection -net {VDD} -pin_pattern {^VDD!$} -power
add_global_connection -net {VDD} -pin_pattern {^VDDARRAY!$} -power
add_global_connection -net {VSS} -pin_pattern {^VSS!$} -ground
