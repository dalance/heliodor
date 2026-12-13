# The platform's adjustment, with more derated layers:
#   Metal2-3   the pin access to the cells takes them, so the global router
#              must leave room there and lift the longer wires to Metal4-5
#   TopMetal1  its power stripes and the vias down to them take tracks that
#              the router does not see
source $::env(PLATFORM_DIR)/fastroute.tcl
set_global_routing_layer_adjustment Metal2 0.50
set_global_routing_layer_adjustment Metal3 0.40
set_global_routing_layer_adjustment TopMetal1 0.20
