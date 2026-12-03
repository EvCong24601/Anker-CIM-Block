# Run in a fresh DC shell: dc_shell-xg-t -f report_SingleMacro_setup.tcl
# By default use the newest timestamped SingleMacro DDC under syn_files_SingleMacro.
# Set SINGLEMACRO_DDC to select another DDC, or SINGLEMACRO_SETUP_NWORST to
# change how many paths per endpoint the detailed report can show.
# After those reports, a 70/30 input/output delay is applied only to list
# port-to-port paths. It is not written back into the DDC.
set syn_dir [file dirname [file normalize [info script]]]
if {[info exists env(SINGLEMACRO_DDC)]} {
    set ddc_file [file normalize $env(SINGLEMACRO_DDC)]
} else {
    set archives [lsort [glob -nocomplain -directory $syn_dir syn_files_SingleMacro/*/SingleMacro.ddc]]
    if {[llength $archives] == 0} {
        error "No SingleMacro.ddc found under $syn_dir/syn_files_SingleMacro"
    }
    set ddc_file [lindex $archives end]
}

set npaths_per_endpoint 10
if {[info exists env(SINGLEMACRO_SETUP_NWORST)]} {
    set npaths_per_endpoint $env(SINGLEMACRO_SETUP_NWORST)
    if {![string is integer -strict $npaths_per_endpoint] || $npaths_per_endpoint < 1} {
        error "SINGLEMACRO_SETUP_NWORST must be a positive integer"
    }
}

# Link both TT 0.8 V corners so a 25C or 85C DDC resolves to its own library.
# The SRAM scalar db remains the 25C model.
set nldm_dir /lamport/shared/hzzhu/techlib/tn22ull/stdcell/TSMCHOME/digital/Front_End/timing_power_noise/NLDM
set hvt_db_25c $nldm_dir/tcbn22ullbwp30p140hvt_110b/tcbn22ullbwp30p140hvttt0p8v25c.db
set svt_db_25c $nldm_dir/tcbn22ullbwp30p140_110b/tcbn22ullbwp30p140tt0p8v25c.db
set hvt_db_85c $nldm_dir/tcbn22ullbwp30p140hvt_110b/tcbn22ullbwp30p140hvttt0p8v85c.db
set svt_db_85c $nldm_dir/tcbn22ullbwp30p140_110b/tcbn22ullbwp30p140tt0p8v85c.db
set sram_db [file normalize $syn_dir/../lib/hdsram256w512btop_tt_scalar.db]
foreach path [list $ddc_file $hvt_db_25c $svt_db_25c $hvt_db_85c $svt_db_85c $sram_db] {
    if {![file readable $path]} { error "Cannot read $path" }
}
set target_library [list $hvt_db_25c]
set link_library [list * $hvt_db_25c $svt_db_25c $hvt_db_85c $svt_db_85c $sram_db]

if {[catch {read_ddc $ddc_file} read_result]} {
    error "Unable to read $ddc_file: $read_result"
}
current_design SingleMacro
if {![link]} { error "Unable to link SingleMacro" }
set unresolved [get_cells -quiet -hierarchical -filter {is_unresolved == true}]
if {[sizeof_collection $unresolved] != 0} { error "SingleMacro contains unresolved references" }
if {[sizeof_collection [all_clocks]] == 0} { error "No clock constraints in $ddc_file" }

set run_name [file tail [file dirname $ddc_file]]
set report_dir [file join $syn_dir reports_SingleMacro $run_name setup_audit]
file mkdir $report_dir

# Use the clock and exceptions stored in the DDC. The original flow uses ns.
report_clock > $report_dir/clocks.rpt
check_timing > $report_dir/check_timing.rpt
report_constraint -max_delay -all_violators -significant_digits 5 > $report_dir/setup_violations.rpt

# The first report inventories endpoints using their worst max-delay path.
# The second can distinguish different startpoints and cones per endpoint.
# Increase the path limits if either report is truncated at the configured cap.
report_timing -delay_type max -slack_lesser_than 0.300 \
    -nworst 1 -max_paths 100000 -path_type short -nosplit -significant_digits 5 \
    > $report_dir/setup_endpoints_lt_300ps.rpt
report_timing -delay_type max -slack_lesser_than 0.300 \
    -nworst $npaths_per_endpoint -max_paths 100000 \
    -path_type full_clock_expanded -input_pins -nets -transition_time -capacitance \
    -nosplit -significant_digits 5 > $report_dir/setup_paths_lt_300ps.rpt

# Applied only after the reports above. Input delay is 70% of the period and
# output delay is 30%, so a port-to-port path has no external setup budget.
# The clock port is excluded. These commands do not change the netlist.
set data_inputs [remove_from_collection [all_inputs] [get_ports clock]]
set data_outputs [all_outputs]
set period [get_attribute [get_clocks clock] period]
set_input_delay -clock clock -max [expr {0.70 * $period}] $data_inputs
set_output_delay -clock clock -max [expr {0.30 * $period}] $data_outputs
report_timing -delay_type max -from $data_inputs -to $data_outputs \
    -nworst 1 -max_paths 100000 -path_type short -nosplit -significant_digits 5 \
    > $report_dir/io_combo_endpoints.rpt
report_timing -delay_type max -from $data_inputs -to $data_outputs \
    -nworst 1 -max_paths 50 -path_type full_clock_expanded \
    -input_pins -nets -transition_time -capacitance \
    -nosplit -significant_digits 5 > $report_dir/io_combo_paths.rpt

puts "Setup reports for $ddc_file written under $report_dir"
exit
