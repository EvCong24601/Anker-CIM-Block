// Regular SRAM cases: independent byte-wise mirror, all masks, isolation/hold, reset_n and
// write-to-compute.
// This file is included inside the parent TB module scope and is not a stand-alone
// compilation unit.
// Shared signals/counters are declared in the parent TB; do not add a module or any
// extra begin/end scope.

// Check the SRAM pins at the sampling edge. The Cluster response can still
// look correct if both SRAMs read the entire row and the output mux selects one OC.
for (genvar macro_id = 0; macro_id < 8; macro_id++) begin : g_check_regular_sram_read
  for (genvar bank = 0; bank < 2; bank++) begin : g_bank
    always @(posedge clock) begin
      logic [1:0] expected_mask;
      logic group_selected;
      logic expected_cen;
      if (reset_n && sram_cs_en && !sram_wr_en && !dut.mbist_test_busy_o) begin
        group_selected = sram_macro_group == 1'(macro_id / 4);
        expected_mask = sram_bank_sel[1] == 1'(bank) ? (2'b01 << sram_bank_sel[0]) : 2'b00;
        expected_cen = !group_selected || (expected_mask == 2'b00);
        if (dut.g_macro[macro_id].u_macro.u_weight_sram.g_bank[bank].u_wrapper.u_sram.CEN !== expected_cen ||
            (group_selected && dut.g_macro[macro_id].u_macro.u_weight_sram.g_bank[bank].u_wrapper.u_sram.read_mask !== expected_mask))
          $fatal(1, "Regular SRAM read select mismatch macro=%0d bank=%0d group=%b OC=%0d",
                 macro_id, bank, sram_macro_group, sram_bank_sel);
      end
    end
  end
end

function automatic logic [1023:0] sram_pattern(int m, int a, int salt);
  logic [1023:0] row;
  for (int b = 0; b < 128; b++) row[8*b+:8] = 8'(m * 37 + a * 13 + b * 7 + salt);
  return row;
endfunction
function automatic logic [1023:0] sram_group_pattern(int group, int oc, int row, int salt);
  logic [1023:0] data, macro_row;
  for (int lane = 0; lane < 4; lane++) begin
    macro_row = sram_pattern(4*group + lane, row, salt);
    data[256*lane+:256] = macro_row[256*oc+:256];
  end
  return data;
endfunction
task automatic record_sram_write(int group, int oc, int row, logic [1023:0] data, logic [3:0] mask);
  for (int lane = 0; lane < 4; lane++)
    if (!mask[lane]) sram_reference[4*group+lane][row][256*oc+:256] = data[256*lane+:256];
endtask
task automatic sram_write(int group, int oc, int row, logic [1023:0] data, logic [3:0] mask, bit selected = 1);
  $display("[CASE_START] time=%0.3f ns suite=sram_write case=%0d group=%0d oc=%0d row=%0d mask=%h cs=%0d",
           $realtime, sram_write_cases, group, oc, row, mask, selected);
  @(negedge clock);
  sram_cs_en = selected;
  sram_wr_en = 1;
  sram_macro_group = 1'(group);
  sram_bank_sel = 2'(oc);
  sram_row_addr = 8'(row);
  sram_wrdata = data;
  sram_wmask = mask;
  @(posedge clock);
  #0.002;
  if (selected) record_sram_write(group, oc, row, data, mask);
  // Release the request immediately after sampling.
  sram_cs_en = 0;
  sram_wr_en = 0;
  sram_macro_group = ~sram_macro_group;
  sram_bank_sel = ~sram_bank_sel;
  sram_row_addr = ~sram_row_addr;
  sram_wmask = ~mask;
  sram_wrdata = ~data;
  @(negedge clock);
  sram_cs_en = 0;
  sram_wr_en = 0;
  sram_write_cases++;
endtask
task automatic sram_read_check(int group, int oc, int row, logic [3:0] mask = 0);
  logic [1023:0] expected;
  for (int lane = 0; lane < 4; lane++)
    expected[256*lane+:256] = sram_reference[4*group+lane][row][256*oc+:256];
  $display("[CASE_START] time=%0.3f ns suite=sram_read case=%0d group=%0d oc=%0d row=%0d mask=%h",
           $realtime, sram_read_checks, group, oc, row, mask);
  @(negedge clock);
  sram_cs_en = 1;
  sram_wr_en = 0;
  sram_macro_group = 1'(group);
  sram_bank_sel = 2'(oc);
  sram_row_addr = 8'(row);
  sram_wmask = mask;
  @(posedge clock);
  #2ns;
  if (!sram_rd_valid || sram_rd_data !== expected)
    $fatal(1, "SRAM read mismatch group=%0d oc=%0d row=%0d mask=%h", group, oc, row, mask);
  if (cmd_ready_o !== 0) $fatal(1, "Command ready during regular SRAM access");
  sram_read_checks++;
  @(negedge clock);
  sram_cs_en = 0;
  #0.002;
  if (!sram_rd_valid || sram_rd_data !== expected)
    $fatal(1, "Read response changed when request CS dropped");
  @(posedge clock);
  #0.002;
  if (sram_rd_valid || sram_rd_data !== 0) $fatal(1, "Read valid did not drain on idle edge");
endtask
task automatic sram_compute_check(bit patched);
  cluster_ctrl_t cfg;
  // Check Hold against the real W4A4 result: the patched Macro5.OC1 is 128, all others
  // are 64.
  int received;
  $display("[CASE_START] time=%0.3f ns suite=sram_compute description=write-to-compute/Hold-refresh W4A4 patched=%0d",
           $realtime, patched);
  @(negedge clock);
  cfg = '0;
  cfg.cim_os_cnt = 1;
  cfg.cim_ws_cnt = 1;
  cfg.cim_as_cnt = 1;
  cfg.cim_reduce_split_mask = 7'h7f;
  cfg.cim_macro_en_mask = 8'hff;
  cfg.cim_macro_oc_mask = 32'hffffffff;
  cfg.cim_precision = 3'd2;  // W4A4, 64 weights per OC, UINT
  act_data_i = {256{4'h1}};
  channel_cmd(cfg);
  fork
    channel_weight(8'd7);
    channel_act({256{4'h1}});
  join
  received = 0;
  repeat (30) begin
    @(negedge clock);
    for (int l = 0; l < 32; l++)
    if (out_valid_o[l]) begin
      if ($signed(psum_data_o[32*l+:32]) != ((patched && l == 21) ? 128 : 64))
        $fatal(1, "SRAM write-to-compute mismatch lane=%0d patched=%0d", l, patched);
      received++;
    end
    if (received == 32 && !dut.batch_active) break;
  end
  if (received != 32) $fatal(1, "SRAM compute did not publish exactly 32 channels");
  repeat (3) @(negedge clock);
endtask
task automatic run_sram_cases;
  int row, group, oc;
  logic [3:0] mask;
  logic [1023:0] data;
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++)
    for (int a = 0; a < 256; a++) sram_write(g, c, a, sram_group_pattern(g, c, a, 0), 4'h0);
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++)
    for (int a = 0; a < 256; a++) sram_read_check(g, c, a);
  // Verify neighboring groups and OCs after each masked write.
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++)
    for (int boundary = 0; boundary < 4; boundary++) begin
      case (boundary)
        0: row = 0;
        1: row = 1;
        2: row = 127;
        default: row = 255;
      endcase
      for (int k = 0; k < 16; k++) begin
        sram_write(g, c, row, sram_group_pattern(g, c, row, k + 91), 4'(k));
        for (int other_group = 0; other_group < 2; other_group++)
          for (int other_oc = 0; other_oc < 4; other_oc++)
            sram_read_check(other_group, other_oc, row, 4'(k));
      end
    end
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++) begin
    sram_write(g, c, 0, '1, 4'h0, 0);
    for (int k = 0; k < 16; k++) sram_read_check(g, c, 0, 4'(k));
  end
  // Back-to-back writes change group, OC, row and mask.
  for (int n = 0; n < 32; n++) begin
    group = n % 2;
    oc = (n + n / 8) % 4;
    row = 200 + n / 8;
    mask = 4'(n);
    data = sram_group_pattern(group, oc, row, n + 171);
    @(negedge clock);
    sram_cs_en = 1;
    sram_wr_en = 1;
    sram_macro_group = 1'(group);
    sram_bank_sel = 2'(oc);
    sram_row_addr = 8'(row);
    sram_wmask = mask;
    sram_wrdata = data;
    @(posedge clock);
    #0.002;
    record_sram_write(group, oc, row, data, mask);
    sram_write_cases++;
  end
  @(negedge clock);
  sram_cs_en = 0;
  sram_wr_en = 0;
  // Reset must preserve all initialized SRAM, including masked neighbors.
  $display("[CASE_START] time=%0.3f ns suite=sram_reset description=reset_n-retains-all-8x256-rows", $realtime);
  reset_n = 0;
  repeat (3) @(negedge clock);
  reset_n = 1;
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++)
    for (int a = 0; a < 256; a++) sram_read_check(g, c, a);
  for (int g = 0; g < 2; g++) for (int c = 0; c < 4; c++)
    sram_write(g, c, 7, {128{8'h11}}, 4'h0);
  sram_compute_check(0);
  sram_read_check(1, 2, 8);
  for (int m = 0; m < 8; m++)
    if (!dut.hold_valid[m] || dut.hold_addr[m] !== (m >= 4 ? 8'd8 : 8'd7))
      $fatal(1, "Ordinary read did not retag only the selected Macro group");
  sram_compute_check(0);
  sram_write(1, 1, 7, {128{8'h22}}, 4'b1101);  // Macro 5, OC1 only.
  if (dut.hold_valid !== 8'hdf) $fatal(1, "Masked write did not invalidate only Macro5 Hold");
  sram_compute_check(1);
  sram_write(1, 1, 7, '1, 4'hf);
  if (dut.hold_valid !== 8'hff) $fatal(1, "All-masked write invalidated Hold");
  // Reading OC2 at one row clobbers only that OC in DOUT. Returning to
  // Row7 with another OC2-only read must not tag the old OC1 value as Row7.
  sram_read_check(1, 1, 8);
  sram_read_check(1, 2, 7);
  if (dut.g_macro[5].u_macro.held_oc_mask !== 4'b0100)
    $fatal(1, "Ordinary read retained stale OC validity from another row");
  sram_compute_check(1);
  $display("PASS sram_rw writes=%0d reads=%0d masks=16 macros=8 rows=256 compute=4", sram_write_cases,
           sram_read_checks);
endtask
