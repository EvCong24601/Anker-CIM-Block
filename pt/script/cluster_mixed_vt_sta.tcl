if {[catch {
    source [file join [file dirname [info script]] cluster_mixed_vt_common.tcl]
    set mapped [mixed_vt_link]
    set corner $::env(POWER_CORNER)
    mixed_vt_read_sdc [file join $mapped cluster_top.sdc] native_4ns.sdc
    puts "NATIVE_SDC_SETUP_AUDIT corner=$corner period_ns=4.0 cmd_i_delay_ns=2.8"
    update_timing -full
    report_global_timing > global_timing.rpt
    report_timing -delay_type max -slack_lesser_than 100 -max_paths 20 -significant_digits 5 -input_pins -nets -nosplit > setup.rpt
    set regs_out [all_registers -edge_triggered -output_pins]
    set regs_data [all_registers -edge_triggered -data_pins]
    set srams [get_cells -hier -filter {ref_name == hdsram256w512btop}]
    set sram_in [get_pins -of_objects $srams -filter {direction == in}]
    set sram_out [get_pins -of_objects $srams -filter {direction == out}]
    set inputs [remove_from_collection [all_inputs] [get_ports clock]]
    set fn [open setup_slack.tsv w]
    puts $fn "path_group\tslack_ns"
    foreach {group from to} [list overall {} {} reg_to_reg $regs_out $regs_data in_to_reg $inputs $regs_data reg_to_out $regs_out [all_outputs] reg_to_sram $regs_out $sram_in sram_to_reg $sram_out $regs_data] {
        set opts [list -delay_type max -slack_lesser_than 100 -max_paths 1]
        if {$from ne {}} {lappend opts -from $from}
        if {$to ne {}} {lappend opts -to $to}
        set p [get_timing_paths {*}$opts]
        if {[sizeof_collection $p] == 1} {
            puts $fn [format "%s\t%.6f" $group [get_attribute $p slack]]
        } else {
            puts $fn "$group\tN/A"
        }
    }
    close $fn
    puts NATIVE_SDC_SETUP_DONE
} msg]} {puts stderr $msg; exit 1}
exit
