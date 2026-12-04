# dc_shell -f syn/script/report_singlemacro_setup.tcl
# Set SINGLEMACRO_DDC to select a TT85 SingleMacro DDC explicitly.
if {[catch {
    set script_dir [file dirname [file normalize [info script]]]
    source [file join $script_dir singlemacro_tt85_libs.tcl]
    if {[info exists ::env(SINGLEMACRO_DDC)]} {
        set ddc [file normalize $::env(SINGLEMACRO_DDC)]
    } else {
        set builds [lsort [glob -nocomplain -directory [file join $repo_dir syn work] singlemacro_*/SingleMacro.ddc]]
        if {![llength $builds]} { error "No SingleMacro DDC found. Set SINGLEMACRO_DDC." }
        set ddc [lindex $builds end]
    }
    if {![file isfile $ddc] || ![file readable $ddc]} { error "Cannot read DDC: $ddc" }
    set nworst 10
    if {[info exists ::env(SINGLEMACRO_SETUP_NWORST)]} {
        set nworst $::env(SINGLEMACRO_SETUP_NWORST)
        if {![string is integer -strict $nworst] || $nworst < 1} {
            error "SINGLEMACRO_SETUP_NWORST must be a positive integer"
        }
    }
    read_ddc $ddc
    current_design SingleMacro
    if {![link]} { error "Could not link SingleMacro from $ddc" }
    set unresolved [get_cells -quiet -hierarchical -filter {is_unresolved == true}]
    if {[sizeof_collection $unresolved] != 0} {
        error "Unresolved SingleMacro instances: [get_object_name $unresolved]"
    }
    set clk [get_clocks -quiet clock]
    if {[sizeof_collection $clk] != 1} { error "No clock constraint in $ddc" }

    set report_dir [file join [file dirname $ddc] setup_audit]
    file mkdir $report_dir
    report_clock > $report_dir/clocks.rpt
    check_timing > $report_dir/check_timing.rpt
    report_constraint -max_delay -all_violators -significant_digits 5 > $report_dir/setup_violations.rpt
    report_timing -delay_type max -slack_lesser_than 0.300 \
        -nworst 1 -max_paths 100000 -path_type short -nosplit -significant_digits 5 \
        > $report_dir/setup_endpoints_lt_300ps.rpt
    report_timing -delay_type max -slack_lesser_than 0.300 \
        -nworst $nworst -max_paths 100000 -path_type full_clock_expanded \
        -input_pins -nets -transition_time -capacitance -nosplit -significant_digits 5 \
        > $report_dir/setup_paths_lt_300ps.rpt

    # Apply diagnostic port delays after the setup audit and keep these reports separate.
    set data_inputs [remove_from_collection [all_inputs] [get_ports clock]]
    set data_outputs [all_outputs]
    set period [get_attribute $clk period]
    set_input_delay -clock clock -max [expr {0.70 * $period}] $data_inputs
    set_output_delay -clock clock -max [expr {0.30 * $period}] $data_outputs
    report_timing -delay_type max -from $data_inputs -to $data_outputs \
        -nworst 1 -max_paths 100000 -path_type short -nosplit -significant_digits 5 \
        > $report_dir/io_combo_endpoints.rpt
    report_timing -delay_type max -from $data_inputs -to $data_outputs \
        -nworst 1 -max_paths 50 -path_type full_clock_expanded \
        -input_pins -nets -transition_time -capacitance -nosplit -significant_digits 5 \
        > $report_dir/io_combo_paths.rpt
    puts "SingleMacro setup reports: $report_dir"
} reason]} {
    puts stderr "SingleMacro setup audit failed: $reason"
    exit 1
}
exit
