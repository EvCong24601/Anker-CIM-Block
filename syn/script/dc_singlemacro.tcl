# dc_shell -f syn/script/dc_singlemacro.tcl
# Compile the production RTL at TT85C and 3.2 ns; SRAM uses the scalar TT25C .db.
if {[catch {
    set script_dir [file dirname [file normalize [info script]]]
    source [file join $script_dir singlemacro_tt85_libs.tcl]
    set rtl_dir [file join $repo_dir RTL macro rtl]
    set run_id singlemacro_[clock format [clock seconds] -format %Y%m%d_%H%M%S]_[pid]
    set run_dir [file join $repo_dir syn work $run_id]
    if {[info exists ::env(SINGLEMACRO_RUN_DIR)]} {
        set run_dir [file normalize $::env(SINGLEMACRO_RUN_DIR)]
    }
    if {[file exists [file join $run_dir WORK]]} {
        error "SingleMacro run directory already contains WORK: $run_dir"
    }
    file mkdir $run_dir
    cd $run_dir
    puts "SingleMacro run directory: $run_dir"
    set_host_options -max_cores 8
    define_design_lib WORK -path [file join $run_dir WORK]
    set_svf [file join $run_dir SingleMacro.svf]
    set_app_var verilogout_show_unconnected_pins true

    set manifest [open [file join $script_dir singlemacro_rtl.f] r]
    set sources [split [read $manifest] \n]
    close $manifest
    foreach entry $sources {
        set entry [string trim $entry]
        if {$entry eq "" || [string match "#*" $entry]} { continue }
        set source_file [file join $rtl_dir $entry]
        if {![analyze -format sverilog -define SYNTHESIS $source_file]} {
            error "Could not analyze $source_file"
        }
    }
    elaborate SingleMacro
    current_design SingleMacro
    if {![link]} { error "Could not link SingleMacro" }
    set unresolved [get_cells -quiet -hierarchical -filter {is_unresolved == true}]
    if {[sizeof_collection $unresolved] != 0} {
        error "Unresolved SingleMacro instances: [get_object_name $unresolved]"
    }
    set srams [get_cells -quiet -hierarchical -filter {ref_name == hdsram256w512btop}]
    set icgs [get_cells -quiet -hierarchical -filter {ref_name == CKLNQD8BWP30P140}]
    if {[sizeof_collection $srams] != 2 || [sizeof_collection $icgs] != 14} {
        error "Expected 2 SRAMs and 14 ICGs, got [sizeof_collection $srams] and [sizeof_collection $icgs]"
    }
    set_dont_touch $srams true
    set_dont_touch $icgs true

    # Standalone macro timing. The parent applies its own I/O constraints.
    create_clock -name clock -period 3.2 [get_ports clock]
    set_clock_uncertainty -setup 0.125 [get_clocks clock]
    set_clock_uncertainty -hold 0.05 [get_clocks clock]
    set_clock_transition 0.1 [get_clocks clock]
    set_clock_latency 0.2 [get_clocks clock]
    set_max_transition 0.4 [current_design]
    set_max_area 0
    set_fix_hold [get_clocks clock]
    set_fix_multiple_port_nets -buffer_constants -all

    source [file join $rtl_dir preserve_csa.tcl]
    source [file join $rtl_dir check_csa.tcl]
    check_csa_structure csa_pre_compile.rpt
    compile_ultra -no_autoungroup
    check_csa_structure SingleMacro.csa.rpt

    check_design > SingleMacro.check.rpt
    report_qor > SingleMacro.qor.rpt
    report_area -hierarchy > SingleMacro.area.rpt
    report_timing -delay_type max -significant_digits 5 > SingleMacro.setup.rpt
    report_timing -delay_type min -significant_digits 5 > SingleMacro.hold.rpt
    report_constraint -all_violators > SingleMacro.violations.rpt
    report_clock_gating -verbose > SingleMacro.icg.rpt
    write_file -format ddc -hierarchy -output SingleMacro.ddc
    write_file -format verilog -hierarchy -output SingleMacro.syn.v -pg
    write_sdf -context verilog -version 1.0 SingleMacro.syn.sdf
    write_sdc SingleMacro.sdc
    set_svf -off
    foreach artifact {SingleMacro.ddc SingleMacro.syn.v SingleMacro.syn.sdf SingleMacro.sdc} {
        if {![file isfile $artifact] || [file size $artifact] == 0} {
            error "Missing synthesis output: $artifact"
        }
    }
} reason]} {
    puts stderr "SingleMacro synthesis failed: $reason"
    exit 1
}
exit
