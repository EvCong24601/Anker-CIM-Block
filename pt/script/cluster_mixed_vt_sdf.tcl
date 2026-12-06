if {[catch {
    source [file join [file dirname [info script]] cluster_mixed_vt_common.tcl]
    mixed_vt_link
    # Preserve the constraints used to export the two GLS SDFs.
    create_clock -name clock -period 4.0 -waveform {0 2.0} [get_ports clock]
    set clk [get_clocks clock]
    set_clock_transition 0.1 $clk
    set_clock_latency 0.2 $clk
    set_clock_uncertainty -setup 0.125 $clk
    set_clock_uncertainty -hold 0.05 $clk
    set inputs [remove_from_collection [all_inputs] [get_ports clock]]
    set_input_delay -clock $clk 0.0 $inputs
    set_output_delay -clock $clk 1.2 [all_outputs]
    set_false_path -setup -from [get_ports {reset_n rstn_config}]
    update_timing -full
    set icg [get_cells -hierarchical -filter {ref_name == CKLNQD8BWP30P140 && full_name =~ *u_memory_gate*}]
    if {[sizeof_collection $icg] != 8} {error "Unexpected SRAM clock gate count"}
    set sample [index_collection $icg 0]
    set cp [get_pins -of_objects $sample -filter {full_name =~ */CP}]
    set q [get_pins -of_objects $sample -filter {full_name =~ */Q}]
    set qnet [get_nets -of_objects $q]
    puts "MEM_CLOCK gate=[get_object_name $sample] pin=[get_object_name $q] nets=[get_object_name $qnet]"
    report_delay_calculation -from $cp -to $q > pt_icg_nominal_delay.rpt
    foreach_in_collection n $qnet { report_net -connections -verbose $n >> pt_icg_load.rpt }
    set srams [get_cells -hierarchical -filter {ref_name == hdsram256w512btop}]
    set sram_ck [get_pins -of_objects [index_collection $srams 0] -filter {full_name =~ */CK}]
    report_attribute $sram_ck > sram_ck.rpt
    write_sdf -version 2.1 -significant_digits 4 cluster_top.pt.sdf
    puts PT_SDF_COMPLETE
} failure]} {
    puts stderr "PT_SDF_ERROR $failure"
    exit 2
}
exit
