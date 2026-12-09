# Attach the separate configuration reset pin on legacy mapped SingleMacros.
proc bind_singlemacro_config_reset {macros} {
    set pins [get_pins -quiet -of_objects $macros -filter {full_name =~ */rstn_config}]
    set macro_count [sizeof_collection $macros]
    if {[sizeof_collection $pins] != $macro_count} {
        error "Expected $macro_count mapped SingleMacro rstn_config pins"
    }
    set reset_net [get_nets -quiet reset_n]
    if {[sizeof_collection $reset_net] != 1} {
        error "Cannot locate the Cluster reset_n net"
    }
    connect_net $reset_net $pins
    foreach_in_collection pin $pins {
        set attached [get_nets -quiet -of_objects $pin]
        if {[sizeof_collection $attached] != 1 || [get_object_name $attached] ne [get_object_name $reset_net]} {
            error "Mapped SingleMacro pin [get_object_name $pin] is not connected to reset_n"
        }
    }
    puts "CLUSTER_CONFIG_RESET_OK ($macro_count SingleMacro instances)"
}
