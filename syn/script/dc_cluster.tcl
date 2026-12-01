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
    set syn_dir [file dirname $script_dir]
    set repo_dir [file dirname $syn_dir]
    set cluster_rtl [file join $repo_dir RTL cluster rtl]
    set macro_dir [file join $repo_dir SingleMacro_sramwrap]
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
    set work_dir [file join $syn_dir work $run_id]
    set unmapped_dir [file join $syn_dir unmapped $run_id]
    set mapped_dir [file join $syn_dir mapped $run_id]
    set report_dir [file join $syn_dir report $run_id]
    file mkdir $work_dir $unmapped_dir $report_dir
    cd $work_dir
    define_design_lib WORK -path $work_dir
    if {[info exists ::env(SLURM_CPUS_PER_TASK)]} {
        set_host_options -max_cores $::env(SLURM_CPUS_PER_TASK)
    }

    set nldm /lamport/shared/hzzhu/techlib/tn22ull/stdcell/TSMCHOME/digital/Front_End/timing_power_noise/NLDM
    set hvt_db [file join $nldm tcbn22ullbwp30p140hvt_110b tcbn22ullbwp30p140hvttt0p8v85c.db]
    set svt_db [file join $nldm tcbn22ullbwp30p140_110b tcbn22ullbwp30p140tt0p8v85c.db]
    set sram_db [file join $macro_dir lib hdsram256w512btop_tt_scalar.db]
    set macro_netlist [file join $macro_dir syn syn_files_SingleMacro \
        20261126_193623_312p5MHz_22nmHVT_TT_sramwrap SingleMacro.syn.v]
    foreach path [list $hvt_db $svt_db $sram_db $macro_netlist] {
        if {![file readable $path] || [file size $path] == 0} {
            error "Missing or unreadable synthesis input: $path"
        }
        puts "SYNTHESIS_INPUT $path"
    }

    set_app_var target_library [list $hvt_db]
    set_app_var synthetic_library [list dw_foundation.sldb]
    set_app_var link_library [concat [list * $hvt_db $svt_db $sram_db] [get_app_var synthetic_library]]
    set_app_var search_path [linsert [get_app_var search_path] 0 $cluster_rtl]
    set_app_var link_preserve_dangling_pins true
    set_app_var verilogout_show_unconnected_pins true

    if {$stage eq "compile"} {
        file mkdir $mapped_dir
        set_svf [file join $mapped_dir ${top}.svf]
    }
    read_verilog $macro_netlist
    set macro_design [get_designs -quiet SingleMacro]
    if {[sizeof_collection $macro_design] != 1} {
        error "The mapped netlist did not define SingleMacro exactly once"
    }

    # Only the Cluster's own ICG wrapper is analyzed. This version uses the SVT
    # ICG name in the TSMC library, while the imported netlist supplies all Macro logic.
    set rtl_files [list \
        [file join $cluster_rtl cluster_pkg.sv] \
        [file join $macro_dir rtl MacroClockGate.sv] \
        [file join $cluster_rtl ClusterReduceTree.sv] \
        [file join $cluster_rtl cluster_top.sv]]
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

    source [file join $script_dir cluster_tt_3p2ns.sdc]
    set_fix_hold [get_clocks clock]
    set_fix_multiple_port_nets -buffer_constants -all
    write_sdc -nosplit [file join $unmapped_dir ${top}.sdc]
    check_design > [file join $report_dir precompile_check_design.rpt]
    report_clock > [file join $report_dir clocks.rpt]
    report_reference -hierarchy > [file join $report_dir precompile_references.rpt]
    puts "CLUSTER_LINK_OK $run_id (8 frozen SingleMacro instances, 16 linked SRAM leaves)"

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
