# Cluster synthesis uses the checked-in mapped SingleMacro and its SRAM model.
proc check_macro_hierarchy {stage} {
    set macros [get_cells -quiet -hierarchical -filter {ref_name == SingleMacro}]
    set srams [get_cells -quiet -hierarchical -filter {ref_name == hdsram256w512btop}]
    if {[sizeof_collection $macros] != 8 || [sizeof_collection $srams] != 16} {
        error "$stage expected 8 SingleMacro instances and 16 SRAM leaves, got [sizeof_collection $macros] and [sizeof_collection $srams]"
    }
    return $macros
}

if {[catch {
    set script_dir [file dirname [file normalize [info script]]]
    source [file join $script_dir .. synopsys_dc.setup]
    set top cluster_top

    set stage compile
    if {[info exists ::env(CLUSTER_SYN_STAGE)]} {
        set stage $::env(CLUSTER_SYN_STAGE)
    }
    if {$stage ni {link compile}} {
        error "Invalid CLUSTER_SYN_STAGE: $stage"
    }
    set run_id "[clock format [clock seconds] -format %Y%m%d_%H%M%S]_[pid]"
    if {[info exists ::env(CLUSTER_SYN_RUN_ID)]} {
        set run_id $::env(CLUSTER_SYN_RUN_ID)
    }
    if {![regexp {^[A-Za-z0-9_-]+$} $run_id]} {
        error "Invalid CLUSTER_SYN_RUN_ID: $run_id"
    }
    set work_dir [file join $WORK_PATH $run_id]
    set unmapped_dir [file join $UNMAPPED_PATH $run_id]
    set mapped_dir [file join $MAPPED_PATH $run_id]
    set report_dir [file join $REPORT_PATH $run_id]
    set log_dir [file join $LOG_PATH $run_id]
    file mkdir $work_dir $unmapped_dir $report_dir $log_dir
    cd $work_dir
    define_design_lib WORK -path $work_dir
    if {[info exists ::env(SLURM_CPUS_PER_TASK)]} {
        set_host_options -max_cores $::env(SLURM_CPUS_PER_TASK)
    }

    set_app_var link_preserve_dangling_pins true
    set_app_var verilogout_show_unconnected_pins true

    if {$stage eq "compile"} {
        file mkdir $mapped_dir
        set_svf [file join $mapped_dir ${top}.svf]
    }
    read_verilog $single_macro_netlist
    set macro_design [get_designs -quiet SingleMacro]
    if {[sizeof_collection $macro_design] != 1} {
        error "The mapped netlist did not define SingleMacro exactly once"
    }

    # Only the Cluster's own ICG wrapper is analyzed. This version uses the SVT
    # ICG name in the TSMC library, while the imported netlist supplies all Macro logic.
    set rtl_files [list \
        [file join $RTL_PATH cluster_pkg.sv] \
        [file join $SINGLE_MACRO_PATH rtl MacroClockGate.sv] \
        [file join $RTL_PATH ClusterReduceTree.sv] \
        [file join $RTL_PATH cluster_top.sv]]
    if {![analyze -format sverilog -define {SYNTHESIS CLUSTER_MAPPED_SINGLEMACRO} $rtl_files]} {
        error "Could not analyze Cluster RTL"
    }
    if {![elaborate $top]} {
        error "Could not elaborate $top"
    }
    current_design $top
    if {![link]} {
        error "Could not link $top"
    }
    set unresolved [get_cells -quiet -hierarchical -filter {is_unresolved == true}]
    if {[sizeof_collection $unresolved] != 0} {
        foreach_in_collection cell $unresolved {
            puts "UNRESOLVED [get_object_name $cell] [get_attribute $cell ref_name]"
        }
        error "Unresolved references after link"
    }
    set macros [check_macro_hierarchy link]
    set_ungroup $macros false
    set_boundary_optimization $macros false
    set_dont_touch $macro_design true
    set_dont_touch $macros true
    puts "CLUSTER_LINK_OK $run_id (8 frozen SingleMacro instances, 16 linked SRAM leaves)"

    source [file join $SCRIPT_PATH cluster_tt_3p2ns.sdc]
    set_fix_hold [get_clocks clock]
    set_fix_multiple_port_nets -buffer_constants -all
    check_timing > [file join $log_dir check_timing.log]
    check_design > [file join $log_dir check_design.log]
    check_mv_design -verbose > [file join $log_dir check_mv_design.log]
    write_sdc -nosplit [file join $unmapped_dir ${top}.sdc]
    report_clock > [file join $report_dir clocks.rpt]
    report_reference -hierarchy > [file join $report_dir precompile_references.rpt]
    report_timing -delay_type max -max_paths 10 > [file join $report_dir precompile_timing_setup.rpt]
    report_timing -delay_type min -max_paths 10 > [file join $report_dir precompile_timing_hold.rpt]
    puts "CLUSTER_PRECOMPILE_CHECKS_DONE $run_id ($log_dir)"

    if {$stage eq "compile"} {
        write_file -format ddc -hierarchy -output [file join $unmapped_dir ${top}.ddc]
        if {![compile_ultra -no_autoungroup]} {
            error "compile_ultra failed for $top"
        }
        foreach_in_collection macro [check_macro_hierarchy compile] {
            if {![get_attribute $macro dont_touch]} {
                error "Missing dont_touch after compile: [get_object_name $macro]"
            }
        }

        check_design > [file join $report_dir check_design.rpt]
        check_timing > [file join $report_dir check_timing.rpt]
        report_qor > [file join $report_dir qor.rpt]
        report_reference -hierarchy > [file join $report_dir references.rpt]
        report_area -hierarchy > [file join $report_dir area.rpt]
        report_timing -delay_type max -max_paths 20 > [file join $report_dir timing_setup.rpt]
        report_timing -delay_type min -max_paths 20 > [file join $report_dir timing_hold.rpt]
        report_constraint -all_violators > [file join $report_dir violations.rpt]
        report_clock_gating -verbose > [file join $report_dir clock_gating.rpt]

        write_file -format ddc -hierarchy -output [file join $mapped_dir ${top}.ddc]
        write_file -format verilog -hierarchy -pg -output [file join $mapped_dir ${top}.syn.v]
        write_sdc -nosplit [file join $mapped_dir ${top}.sdc]
        write_sdf -context verilog [file join $mapped_dir ${top}.syn.sdf]
        set_svf -off
        puts "CLUSTER_COMPILE_OK $mapped_dir"
    }
} reason]} {
    puts stderr "CLUSTER_SYN_FAILED $reason"
    exit 1
}
exit
