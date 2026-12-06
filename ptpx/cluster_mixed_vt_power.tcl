if {[catch {
    source [file join [file dirname [info script]] ../pt/script/cluster_mixed_vt_common.tcl]
    # Time-based power follows the timestamps in the shared 250 MHz FSDB.
    set period 4.0
    set sim [file normalize $::env(CASE_DIR)]
    set windows_file [file join $sim issue_windows.txt]
    if {[info exists ::env(POWER_WINDOWS_FILE)]} {
        set windows_file $::env(POWER_WINDOWS_FILE)
    }
    set_app_var power_enable_analysis true
    set_app_var power_analysis_mode time_based
    set mapped [mixed_vt_link]
    mixed_vt_read_sdc [file join $mapped cluster_top.sdc] cluster_power.sdc
    set corner $::env(POWER_CORNER)
    set fd [open $windows_file]
    set windows {}
    set duration 0.
    set reads 0
    while {[gets $fd line] >= 0} {
        lassign $line start stop n
        lappend windows $start $stop
        set duration [expr {$duration+$stop-$start}]
        incr reads $n
    }
    close $fd
    if {$duration <= 0} {error "No issue cycles"}
    puts "POWER_INPUT mode=time_based corner=$corner fsdb_period_ns=$period active_ns=$duration windows=[expr {[llength $windows]/2}]"
    set_power_analysis_options -waveform_format none
    read_fsdb $sim/compute.fsdb -strip_path tb_power/dut -time $windows
    check_power > check_power.rpt
    update_power
    report_switching_activity > activity.rpt
    report_power -verbose -nosplit > power.rpt
    report_power -hierarchy -levels 2 -nosplit > hierarchy.rpt
    # External SRAM read estimate used by the W8A8 summary, in pJ per 512-bit read.
    set energy_per_read [dict get {tt0p8v85c 6.144 ssg0p72v0c 5.376} $corner]
    set fd [open sram_read.rpt w]
    puts $fd "reads $reads energy_pJ [expr {$reads*$energy_per_read}] fsdb_active_ns $duration fsdb_period_ns $period fsdb_mW [expr {$reads*$energy_per_read/$duration}]"
    close $fd
    puts POWER_COMPLETE
} msg]} {puts stderr $msg; exit 1}
exit
