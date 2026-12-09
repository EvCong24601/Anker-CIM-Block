# Bind the read mask when importing a mapped SingleMacro with the new port.
proc bind_singlemacro_sram_read_mask {macros} {
    set macro_pins [get_pins -quiet -of_objects $macros]
    set mask_pins [dict create]
    foreach_in_collection pin $macro_pins {
        set name [get_object_name $pin]
        if {[regexp {/sram_roc_mask\[([0-3])\]$} $name -> bit]} {
            dict lappend mask_pins $bit $pin
        }
    }
    set macro_count [sizeof_collection $macros]
    for {set bit 0} {$bit < 4} {incr bit} {
        set net [get_nets -quiet -regexp [format {^regular_oc_mask\[%d\]$} $bit]]
        if {[sizeof_collection $net] != 1} {
            error "Cannot locate Cluster SRAM read-mask net bit $bit"
        }
        if {![dict exists $mask_pins $bit] || [llength [dict get $mask_pins $bit]] != $macro_count} {
            error "Expected $macro_count SingleMacro SRAM read-mask pins for bit $bit"
        }
        set net_name [get_object_name $net]
        foreach pin [dict get $mask_pins $bit] {
            set name [get_object_name $pin]
            set attached [get_nets -quiet -of_objects $pin]
            if {[sizeof_collection $attached] == 0} {
                connect_net $net $pin
                set attached [get_nets -quiet -of_objects $pin]
            }
            if {[sizeof_collection $attached] != 1 || [get_object_name $attached] ne $net_name} {
                error "Mapped SingleMacro pin $name is not connected to $net_name"
            }
        }
    }
    puts "CLUSTER_SRAM_READ_MASK_OK ($macro_count SingleMacro instances)"
}
