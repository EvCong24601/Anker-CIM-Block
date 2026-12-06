set clk_period 4.0
create_clock -name clock -period $clk_period [get_ports clock]
set_clock_uncertainty -setup 0.125 [get_clocks clock]
set_clock_uncertainty -hold 0.05 [get_clocks clock]
set_clock_transition 0.1 [get_clocks clock]
set_clock_latency 0.2 [get_clocks clock]

set input_ports [remove_from_collection [all_inputs] [get_ports clock]]
set_input_delay -clock clock [expr {$clk_period * 0.70}] $input_ports
set_output_delay -clock clock [expr {$clk_period * 0.30}] [all_outputs]

set_max_transition 0.4 [current_design]
set_max_area 0
