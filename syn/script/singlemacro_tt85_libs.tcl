# Shared by the SingleMacro compile and setup audit.
set repo_dir [file normalize [file join [file dirname [info script]] ../..]]
set nldm_dir /lamport/shared/hzzhu/techlib/tn22ull/stdcell/TSMCHOME/digital/Front_End/timing_power_noise/NLDM
if {[info exists ::env(SINGLEMACRO_NLDM_DIR)]} {
    set nldm_dir $::env(SINGLEMACRO_NLDM_DIR)
}
set hvt_db [file join $nldm_dir tcbn22ullbwp30p140hvt_110b tcbn22ullbwp30p140hvttt0p8v85c.db]
set svt_db [file join $nldm_dir tcbn22ullbwp30p140_110b tcbn22ullbwp30p140tt0p8v85c.db]
# The SRAM scalar library is characterized at TT, 0.8 V, 25 C.
set sram_db [file join $repo_dir SingleMacro_sramwrap lib hdsram256w512btop_tt_scalar.db]
foreach path [list $hvt_db $svt_db $sram_db] {
    if {![file isfile $path] || ![file readable $path] || [file size $path] == 0} {
        error "Missing or unreadable synthesis library: $path"
    }
}
set_app_var target_library [list $hvt_db]
set_app_var link_library [list * $hvt_db $svt_db $sram_db]
