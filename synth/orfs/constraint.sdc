current_design syn_core
set clk_period 30.0
create_clock -name core_clock -period $clk_period [get_ports clk]
set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] [get_ports clk]]
set_input_delay  [expr {$clk_period * 0.2}] -clock core_clock $non_clock_inputs
set_output_delay [expr {$clk_period * 0.2}] -clock core_clock [all_outputs]
