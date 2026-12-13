# The platform's grid with its straps moved from M5-6 to M8-9, which the core
# alone may take. Sparse M5 straps tie the rails to M8 and reach the macros'
# M4 pins.
set_voltage_domain -name {CORE} -power {VDD} -ground {VSS}

define_pdn_grid -name {top} -voltage_domains {CORE} -pins {M9}
add_pdn_stripe -grid {top} -layer {M1} -width {0.018} -pitch {0.54} -offset {0} -followpins
add_pdn_stripe -grid {top} -layer {M2} -width {0.018} -pitch {0.54} -offset {0} -followpins
add_pdn_stripe -grid {top} -layer {M5} -width {0.12} -spacing {0.072} -pitch {10.8} -offset {0.300}
add_pdn_stripe -grid {top} -layer {M8} -width {0.44} -spacing {0.2} -pitch {10.8} -offset {1.0}
add_pdn_stripe -grid {top} -layer {M9} -width {0.44} -spacing {0.2} -pitch {10.8} -offset {1.0}
add_pdn_connect -grid {top} -layers {M1 M2}
add_pdn_connect -grid {top} -layers {M2 M5}
add_pdn_connect -grid {top} -layers {M5 M8}
add_pdn_connect -grid {top} -layers {M8 M9}

define_pdn_grid -name {CORE_macro_grid_1} -voltage_domains {CORE} -macro \
  -orient {R0 R180 MX MY} -halo {1.9 1.9 1.9 1.9} -default
add_pdn_connect -grid {CORE_macro_grid_1} -layers {M4 M5}
define_pdn_grid -name {CORE_macro_grid_2} -voltage_domains {CORE} -macro \
  -orient {R90 R270 MXR90 MYR90} -halo {1.9 1.9 1.9 1.9} -default
add_pdn_connect -grid {CORE_macro_grid_2} -layers {M4 M5}
