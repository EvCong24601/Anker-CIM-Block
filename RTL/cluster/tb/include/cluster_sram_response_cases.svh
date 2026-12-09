// Independent SRAM response scoreboard. Requests use live pins only at the
// sampling edge; the expected response then stays independent of those pins.
logic [1023:0] response_memory[0:7][0:255];
logic expected_sram_valid = 0;
logic [1023:0] expected_sram_data = '0;
realtime response_data_ready_at;
int sram_response_checks = 0;
always @(posedge clock or negedge reset_n) begin : check_sampled_sram_response
  int macro_base, oc;
  if (!reset_n) begin
    expected_sram_valid = 0;
    expected_sram_data  = '0;
  end else begin
    macro_base = sram_macro_group ? 4 : 0;
    oc = int'(sram_bank_sel);
    expected_sram_valid = sram_cs_en && !sram_wr_en;
    response_data_ready_at = $realtime + 0.8ns;
    expected_sram_data = '0;
    for (int lane = 0; lane < 4; lane++) begin
      if (expected_sram_valid)
        expected_sram_data[256*lane+:256] = response_memory[macro_base+lane][sram_row_addr][256*oc+:256];
      if (sram_cs_en && sram_wr_en && !sram_wmask[lane])
        response_memory[macro_base+lane][sram_row_addr][256*oc+:256] = sram_wrdata[256*lane+:256];
    end
  end
end
always @(posedge clock) begin
  #2ns;  // Compare within this response cycle, after the model updates DOUT.
  if (sram_rd_valid !== expected_sram_valid || sram_rd_data !== expected_sram_data)
    $fatal(1, "SRAM_RESPONSE: sampled valid/data mismatch");
  if (reset_n) sram_response_checks++;
end
// Check after requests change between edges, including CS and read/write.
always @(sram_cs_en or sram_wr_en or sram_macro_group or sram_bank_sel or sram_row_addr) begin
  #0.004;
  if (reset_n && (sram_rd_valid !== expected_sram_valid ||
      ((!expected_sram_valid || $realtime > response_data_ready_at) && sram_rd_data !== expected_sram_data)))
    $fatal(1, "SRAM_RESPONSE: live request changed the previous response");
end

task automatic run_sram_response_suite();
  logic [1023:0] saved;
  int group, oc, a;
  $display("[CASE_START] time=%0.3f ns suite=sram_response description=cross-group-and-OC/read-idle-write/reset_n",
           $realtime);
  for (int macro_id = 0; macro_id < 8; macro_id++)
    for (int row_id = 0; row_id < 2; row_id++)
      load_weight_row(macro_id, 8'(3 + 4 * row_id), sram_pattern(macro_id, 3 + 4 * row_id, 91));
  for (int n = 0; n < 32; n++) begin
    group = n % 2;
    oc = (n + n / 8) % 4;
    a = n % 4 < 2 ? 3 : 7;
    @(negedge clock);
    sram_cs_en = 1;
    sram_wr_en = 0;
    sram_macro_group = 1'(group);
    sram_bank_sel = 2'(oc);
    sram_row_addr = 8'(a);
    @(posedge clock);
    #0.002;
    saved = sram_group_pattern(group, oc, a, 91);
    if (!sram_rd_valid) $fatal(1, "SRAM_RESPONSE: consecutive response missing");
    // Change the live pins after sampling and before DOUT updates.
    sram_macro_group = !sram_macro_group;
    sram_bank_sel = 2'(oc + 1);
    sram_row_addr = 8'(a == 3 ? 7 : 3);
    #2ns;
    if (!sram_rd_valid || sram_rd_data !== saved) $fatal(1, "SRAM_RESPONSE: group or OC changed response early");
  end
  @(negedge clock);
  sram_cs_en = 0;
  #0.002;
  if (!sram_rd_valid || sram_rd_data !== saved) $fatal(1, "SRAM_RESPONSE: CS truncated response");
  @(posedge clock);
  #0.002;
  if (sram_rd_valid || sram_rd_data !== 0) $fatal(1, "SRAM_RESPONSE: idle valid did not clear");
  @(negedge clock);
  sram_cs_en = 1;
  sram_wr_en = 0;
  sram_macro_group = 0;
  sram_bank_sel = 0;
  sram_row_addr = 3;
  @(posedge clock);
  #0.002;
  saved = sram_group_pattern(0, 0, 3, 91);
  sram_wr_en = 1;
  sram_wmask = 4'h0;
  sram_wrdata = '1;
  #2ns;
  if (!sram_rd_valid || sram_rd_data !== saved) $fatal(1, "SRAM_RESPONSE: write request truncated read");
  @(posedge clock);
  #0.002;
  if (sram_rd_valid) $fatal(1, "SRAM_RESPONSE: write produced read valid");
  @(negedge clock);
  sram_wr_en = 0;
  @(posedge clock);
  #1;
  reset_n = 0;
  #0.002;
  if (sram_rd_valid || sram_rd_data !== 0) $fatal(1, "SRAM_RESPONSE: async reset_n did not cancel response");
  @(negedge clock);
  sram_cs_en = 0;
  reset_n = 1;
  repeat (3) @(negedge clock);
  $display("PASS sram_response reads=32 macros=8 checks=%0d request_hold=1 async_reset=1", sram_response_checks);
endtask
