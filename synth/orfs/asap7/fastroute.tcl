# The platform's adjustment, with M2-3 derated further: the pin access to the
# cells takes them, so the global router must leave room there and lift the
# longer wires to the upper layers.
source $::env(PLATFORM_DIR)/fastroute.tcl
set_global_routing_layer_adjustment M2 0.50
set_global_routing_layer_adjustment M3 0.40
