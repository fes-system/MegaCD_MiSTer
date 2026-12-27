# The request and acknowledgement are held until the other clock domain
# responds. PLL lock is asynchronous. Only the first stage in each two-flop
# chain has no synchronous launch edge. All second stages and the memory,
# capture and system clocks remain timed.
foreach mcd_stage {req_meta ack_meta lock_meta} {
    set mcd_first [get_registers -nowarn "${base}|emu|region_ctl|${mcd_stage}"]
    if {[get_collection_size $mcd_first] != 1} {error "mister.megacd synchronizer $mcd_stage changed"}
    set_false_path -to $mcd_first
}
