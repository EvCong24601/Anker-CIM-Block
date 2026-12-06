set mixed_vt_repo [file normalize [file join [file dirname [info script]] ../..]]

proc mixed_vt_link {} {
    global mixed_vt_repo
    set corner $::env(POWER_CORNER)
    if {$corner ni {tt0p8v85c ssg0p72v0c}} {
        error "Unsupported POWER_CORNER: $corner"
    }

    set mapped [file join $mixed_vt_repo syn artifacts 20261205_ssg0_mixed_4ns]
    if {[info exists ::env(CLUSTER_MAPPED_DIR)]} {
        set mapped [file normalize $::env(CLUSTER_MAPPED_DIR)]
    }
    set nldm_dir /lamport/shared/hzzhu/techlib/tn22ull/stdcell/TSMCHOME/digital/Front_End/timing_power_noise/NLDM
    if {[info exists ::env(ANKER_NLDM_DIR)]} {
        set nldm_dir $::env(ANKER_NLDM_DIR)
    }
    set libs [list *]
    foreach vt {hvt {} lvt} {
        set stem tcbn22ullbwp30p140$vt
        lappend libs [file join $nldm_dir ${stem}_110b ${stem}${corner}.db]
    }
    lappend libs [file join $mixed_vt_repo SingleMacro_sramwrap lib hdsram256w512btop_tt_scalar.db]
    set_app_var link_path $libs
    set_app_var link_create_black_boxes false
    set cores 4
    if {[info exists ::env(SLURM_CPUS_PER_TASK)]} {
        set cores $::env(SLURM_CPUS_PER_TASK)
    }
    set_host_options -max_cores $cores
    read_verilog [file join $mapped cluster_top.syn.v]
    if {![link_design cluster_top]} {error "Could not link the mixed-VT Cluster"}
    if {[sizeof_collection [get_cells -hier -filter {ref_name == hdsram256w512btop}]] != 16} {
        error "Expected 16 SRAM instances"
    }
    return $mapped
}

proc mixed_vt_read_sdc {source_sdc pt_sdc} {
    set fd [open $source_sdc r]
    set sdc [read $fd]
    close $fd
    # DC writes the packed command fields by name. PT exposes them as 102 cmd_i bits.
    set cmd_pattern {^set_input_delay -clock clock +2\.8(?:0*)? +\[get_ports \{cmd_i[^\n]+$}
    if {[regsub -all -line $cmd_pattern $sdc {} sdc] != 102 ||
        [sizeof_collection [get_ports cmd_i*]] != 102} {
        error "Native SDC packed command alias audit failed"
    }
    append sdc "\n" {set_input_delay -clock clock 2.8 [get_ports cmd_i*]} "\n"
    set fd [open $pt_sdc w]
    puts $fd $sdc
    close $fd
    read_sdc $pt_sdc
    set clocks [get_clocks clock]
    if {[sizeof_collection $clocks] != 1 || abs([get_attribute $clocks period] - 4.0) > 0.001} {
        error "Expected one 4 ns clock in the native SDC"
    }
}
