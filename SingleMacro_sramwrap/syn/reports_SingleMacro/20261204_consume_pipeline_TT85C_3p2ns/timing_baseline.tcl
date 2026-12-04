if {[catch {
    source [file join $::env(ANKER_STA_SOURCE) syn script singlemacro_tt85_libs.tcl]
    read_ddc $::env(SINGLEMACRO_DDC)
    current_design SingleMacro
    if {![link]} {error "Link failed"}

    proc report_cone {stem args} {
        foreach check {max min} {
            report_timing -delay_type $check -max_paths 10 -significant_digits 5 \
                -input_pins -nets -capacitance -transition_time {*}$args > ${stem}_${check}.rpt
        }
    }

    set data_pins [all_registers -data_pins]
    set csa_d [filter_collection $data_pins {full_name =~ *sum_row_q_reg* || full_name =~ *carry_row_q_reg*}]
    set output_d [filter_collection $data_pins {full_name =~ cim_odata_reg*}]
    set mode_q [get_pins -of_objects [get_cells {mode_w*_in_reg* signed_en_in_reg*}] -filter {pin_direction == out}]
    set act_q [get_pins -of_objects [get_cells {activation_in_reg*}] -filter {pin_direction == out}]
    set srams [get_cells -hierarchical -filter {ref_name == hdsram256w512btop}]
    set sram_q [get_pins -of_objects $srams -filter {pin_direction == out}]
    set sram_d [get_pins -of_objects $srams -filter {pin_direction == in && name != CK}]
    set icg_en [get_pins -of_objects [get_cells -hierarchical -filter {ref_name == CKLNQD8BWP30P140}] -filter {name == E}]
    foreach collection [list $csa_d $output_d $mode_q $act_q $sram_q $sram_d $icg_en] {
        if {[sizeof_collection $collection] == 0} {error "Missing STA path selector"}
    }
    report_cone into_csa -to $csa_d
    report_cone mode_to_csa -through $mode_q -to $csa_d
    report_cone act_to_csa -through $act_q -to $csa_d
    report_cone sram_to_csa -through $sram_q -to $csa_d
    report_cone into_sram -to $sram_d
    report_cone into_result -to $output_d
    report_cone clock_gates -to $icg_en
    # The standalone clock leaves external inputs unconstrained. Add the
    # Cluster-style delays for separate input-to-ICG checks on this snapshot.
    set inputs [remove_from_collection [all_inputs] [get_ports clock]]
    set_input_delay -clock clock -max 2.24 $inputs
    set_input_delay -clock clock -min 0.0 $inputs
    report_cone input_to_clock_gates -from $inputs -to $icg_en
    report_constraint -all_violators -significant_digits 5 > compare_sta.rpt
} reason]} {
    puts stderr $reason
    exit 1
}
exit
