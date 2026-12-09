`timescale 1ns/1ps
module tb_ClusterMbist #(parameter bit USE_CLOCK_GATING = 1);
  import cluster_pkg::*;

  // The pipelined comparisons overlap the next SRAM operation.
  localparam int MBIST_MIN_CYCLES = 9400;
  localparam int MBIST_TIMEOUT_CYCLES = 9600;
  logic clock = 0, reset_n = 0;
  always #5 clock = !clock;
  cluster_ctrl_t cmd_i = '0;
  logic cmd_valid_i = 0, act_valid_i = 0, weight_valid_i = 0;
  wire cmd_ready_o, act_ready_o, weight_ready_o;
  logic [1023:0] act_data_i = {256{4'h1}};
  logic [7:0] weight_raddr_i = 37;
  logic sram_cs_en = 0, sram_wr_en = 0, sram_macro_group = 0;
  logic [1:0] sram_bank_sel = 0;
  logic [7:0] sram_row_addr = 37;
  logic [3:0] sram_wmask = 0;
  logic [1023:0] sram_wrdata = 0;
  logic [7:0] timing_config_i = 0;
  logic waen_i = 0, raen_i = 0;
  wire [1023:0] sram_rd_data, raw_psum;
  wire sram_rd_valid;
  wire [31:0] psum_valid;

  logic [2:0] mbist_macro_id_i = 0;
  logic [63:0] mbist_test_red_sbk_i = 0;
  logic mbist_repair_we_i = 0;
  logic mbist_test_memory_start_i = 0;
  wire [63:0] mbist_test_error_sbk_o;
  // wire mbist_repair_done_i;  // Temporarily disabled.
  wire [7:0] mbist_repair_done_o;
  wire mbist_test_busy_o, mbist_test_done_o, mbist_test_memory_valid_o, mbist_out_of_repair_o;
  cluster_top #(.USE_CLOCK_GATING(USE_CLOCK_GATING)) dut (.*);

  for (genvar m = 0; m < 8; m++) begin : g_timing_broadcast_check
    for (genvar bank = 0; bank < 2; bank++) begin : g_bank
      always @(negedge clock) if (reset_n) begin
        if (dut.g_macro[m].u_macro.u_weight_sram.g_bank[bank].u_wrapper.timing_config !== dut.timing_config_q ||
            dut.g_macro[m].u_macro.u_weight_sram.g_bank[bank].u_wrapper.waen !== dut.waen_q ||
            dut.g_macro[m].u_macro.u_weight_sram.g_bank[bank].u_wrapper.raen !== dut.raen_q)
          $fatal(1, "SRAM timing control broadcast failed macro=%0d bank=%0d", m, bank);
      end
    end
  end

  // Hold physical cells stuck low between write and read edges. Repair
  // bypasses the same physical fault during both retest and functional use.
  bit inject_single, inject_double;
  for (genvar bank = 0; bank < 2; bank++) begin : g_bank_fault
    for (genvar sbk = 0; sbk < 4; sbk++) begin : g_subbank_fault
      // Distinct column numbers expose swapped bytes in either direction.
      localparam int COLUMN = 12 + 7*(4*bank + sbk);
      always @(negedge clock)
        if (inject_single)
          dut.g_macro[5].u_macro.u_weight_sram.g_bank[bank].u_wrapper.u_sram.physical_mem[256*sbk+37][COLUMN] = 0;
    end
  end
  always @(negedge clock) begin
    if (inject_double)
      dut.g_macro[2].u_macro.u_weight_sram.g_bank[1].u_wrapper.u_sram.physical_mem[37][19:18] = 0;
  end

  task automatic launch(input logic [2:0] id, input logic [63:0] cfg);
    mbist_macro_id_i = id;
    mbist_test_red_sbk_i = cfg;
    mbist_repair_we_i = 0;
    mbist_test_memory_start_i = 1;
    @(negedge clock);
    mbist_test_memory_start_i = 0;
    // Repair input remains independently applied while this Macro is selected.
    // Cluster accepts the sampled start pulse one edge later.
    @(negedge clock);
    if ({mbist_test_busy_o, mbist_test_done_o} !== 2'b10) $fatal(1, "launch status");
  endtask

  task automatic write_repair(input logic [2:0] id, input logic [63:0] cfg);
    logic [7:0] expected_before;
    expected_before = mbist_repair_done_o & ~(8'b1 << id);
    mbist_macro_id_i = id;
    mbist_test_red_sbk_i = cfg;
    mbist_repair_we_i = 1;
    @(negedge clock);
    mbist_repair_we_i = 0;
    if (mbist_repair_done_o !== expected_before)
      $fatal(1, "repair done bit did not clear on write id=%0d", id);
    repeat (2) begin
      @(negedge clock);
      if (mbist_repair_done_o !== expected_before)
        $fatal(1, "repair done bit asserted before N+3 id=%0d", id);
    end
    @(negedge clock);
    if (mbist_repair_done_o !== (expected_before | (8'b1 << id)))
      $fatal(1, "repair done bit missing at N+3 id=%0d", id);
  endtask

  task automatic finish_test(input logic [2:0] id);
    int cycles;
    cycles = 0;
    while (mbist_test_busy_o && cycles < MBIST_TIMEOUT_CYCLES) begin
      if (mbist_test_done_o !== 0 || cmd_ready_o !== 0) $fatal(1, "busy protocol");
      if (cycles == 10 && dut.bist_busy !== (8'b1 << id)) $fatal(1, "wrong Macro active");
      @(negedge clock);
      cycles++;
    end
    if (cycles < MBIST_MIN_CYCLES || {mbist_test_busy_o,mbist_test_done_o} !== 2'b01)
      $fatal(1, "premature completion or timeout id=%d cycles=%d", id, cycles);
  endtask

  task automatic access_row(input logic [2:0] id, input bit write_access,
                            input logic [3:0] mask, input logic [1023:0] data);
    int lane;
    lane = int'(id[1:0]);
    sram_macro_group = id[2];
    sram_wr_en = write_access;
    sram_wmask = ~(4'b0001 << lane);
    for (int oc = 0; oc < 4; oc++) begin
      sram_bank_sel = 2'(oc);
      sram_cs_en = !write_access || !mask[oc];
      sram_wrdata = '0;
      sram_wrdata[256*lane+:256] = data[256*oc+:256];
      @(negedge clock);
      if (!write_access && (sram_rd_valid !== 1 || sram_rd_data[256*lane+:256] !== data[256*oc+:256]))
        $fatal(1, "functional read failed id=%d oc=%d", id, oc);
    end
    sram_cs_en = 0;
    sram_wr_en = 0;
    @(negedge clock);
  endtask

  // One W4A4 dot product on OC0 of Macro 5, all 64 activations equal 1.
  task automatic compute(input int expected, output int latency);
    bit cmd_sent, act_sent, weight_sent;
    cmd_i.cim_os_cnt = 1;
    cmd_i.cim_as_cnt = 1;
    cmd_i.cim_ws_cnt = 1;
    cmd_i.cim_reduce_split_mask = '1;
    cmd_i.cim_macro_en_mask = 8'h20;
    cmd_i.cim_macro_oc_mask = 32'h0010_0000;
    cmd_i.cim_precision = 2;
    {cmd_valid_i, act_valid_i, weight_valid_i} = 3'b111;
    do begin
      @(posedge clock);
      cmd_sent |= cmd_valid_i && cmd_ready_o;
      act_sent |= act_valid_i && act_ready_o;
      weight_sent |= weight_valid_i && weight_ready_o;
      @(negedge clock);
      {cmd_valid_i, act_valid_i, weight_valid_i} = {~cmd_sent, ~act_sent, ~weight_sent};
    end while (!(cmd_sent && act_sent && weight_sent));
    latency = 0;
    while (!psum_valid && latency < 12) begin
      @(negedge clock);
      latency++;
    end
    if (psum_valid !== 32'h0010_0000 || raw_psum[32*20+:32] !== expected)
      $fatal(1, "compute result mask=%h lane20=%d expected=%d", psum_valid, raw_psum[32*20+:32], expected);
    repeat (8) @(negedge clock);
  endtask

  localparam logic [63:0] REPAIR5 = 64'hbdb6afa8_a19a938c;
  localparam logic [1023:0] ONES = {256{4'h1}};
  // Corrupt only the final read in the entire sequence. Earlier reads of
  // this cell pass, so the error must survive the final compare-to-result edge.
  wire final_read = dut.g_macro[7].u_macro.u_weight_sram.g_bank[0].u_wrapper.mbist_test_ren &&
                    dut.g_macro[7].u_macro.u_weight_sram.g_bank[0].u_wrapper.u_mbist.case_id == 17 &&
                    dut.g_macro[7].u_macro.u_weight_sram.g_bank[0].u_wrapper.macro_addr == 255;
  bit inject_final_read;
  // Inject after the controller launches the read and before CK samples it.
  always @(negedge clock)
    if (inject_final_read && final_read)
      dut.g_macro[7].u_macro.u_weight_sram.g_bank[0].u_wrapper.u_sram.physical_mem[255][5] = 0;

  int before_latency, after_latency;
  initial begin
    repeat (3) @(negedge clock);
    reset_n = 1;
    if (mbist_repair_done_o !== '0) $fatal(1, "repair done reset value");
    timing_config_i = 8'hA5;
    waen_i = 1;
    raen_i = 0;
    if ({dut.timing_config_q, dut.waen_q, dut.raen_q} !== 10'b0)
      $fatal(1, "timing control changed before sampling edge");
    @(negedge clock);
    if ({dut.timing_config_q, dut.waen_q, dut.raen_q} !== {8'hA5, 1'b1, 1'b0})
      $fatal(1, "timing control sample failed");
    timing_config_i = 8'h3C;
    waen_i = 0;
    raen_i = 1;
    @(negedge clock);
    if ({dut.timing_config_q, dut.waen_q, dut.raen_q} !== {8'h3C, 1'b0, 1'b1})
      $fatal(1, "timing control resample failed");
    access_row(3, 1, 0, ~ONES);
    access_row(5, 1, 0, ONES);
    compute(64, before_latency);
    inject_single = 1;
    launch(5, 0);
    finish_test(5);
    if ({mbist_test_memory_valid_o, mbist_out_of_repair_o} !== 2'b00 ||
        mbist_test_error_sbk_o !== REPAIR5) $fatal(1, "repairable report %h", mbist_test_error_sbk_o);
    if (dut.hold_valid[5] !== 0 || dut.g_macro[5].u_macro.hold_valid !== 0)
      $fatal(1, "stale functional hold");

    // Return the repair code while start remains low, as in the standalone
    // SRAM template. It must take effect before the second MBIST run.
    write_repair(5, REPAIR5);
    if (mbist_test_busy_o !== 0 || dut.g_macro[5].u_macro.repair_config !== REPAIR5)
      $fatal(1, "repair write did not update selected Macro");
    mbist_test_red_sbk_i = ~REPAIR5;
    @(negedge clock);
    if (dut.g_macro[5].u_macro.repair_config !== REPAIR5)
      $fatal(1, "repair register changed while write enable was low");
    access_row(5, 1, 0, ONES);
    access_row(5, 0, 0, ONES);

    launch(5, ~REPAIR5);
    finish_test(5);
    if ({mbist_test_memory_valid_o, mbist_out_of_repair_o, mbist_test_error_sbk_o} !== {2'b10,64'd0})
      $fatal(1, "repair retest");

    inject_double = 1;
    launch(2, 0);
    // An unrelated start pulse while busy must leave the active request alone.
    repeat (4) @(negedge clock);
    mbist_test_memory_start_i = 1;
    @(negedge clock);
    mbist_test_memory_start_i = 0;
    finish_test(2);
    if ({mbist_test_memory_valid_o, mbist_out_of_repair_o} !== 2'b01 ||
        mbist_test_error_sbk_o[39] !== 1 || (mbist_test_error_sbk_o & ~64'hff00000000) !== 0)
      $fatal(1, "unrepairable report %h", mbist_test_error_sbk_o);
    if (dut.g_macro[5].u_macro.repair_config !== REPAIR5) $fatal(1, "lost repair configuration");
    access_row(3, 0, 0, ~ONES);
    access_row(5, 0, 0, '0);
    access_row(5, 1, 0, ONES);
    access_row(5, 1, 4'b1110, {256{4'hf}});
    access_row(5, 0, 0, {{192{4'h1}},{64{4'hf}}});
    compute(960, after_latency);
    if (before_latency != after_latency) $fatal(1, "compute latency changed");

    write_repair(7, '1);
    launch(7, '1);
    repeat (20) @(negedge clock);
    write_repair(0, 64'h9182736455aacc33);
    if (dut.g_macro[0].u_macro.repair_config !== 64'h9182736455aacc33)
      $fatal(1, "Macro0 repair setup before system reset");
    reset_n = 0;
    #1;
    if ({mbist_test_busy_o, mbist_test_done_o, dut.bist_busy,
         dut.timing_config_q, dut.waen_q, dut.raen_q,
         dut.g_macro[5].u_macro.repair_config,
         dut.g_macro[0].u_macro.repair_config,
         dut.g_macro[7].u_macro.repair_config,
         mbist_repair_done_o} !== '0)
      $fatal(1, "system reset did not asynchronously clear MBIST and configuration state");
    @(negedge clock);
    reset_n = 1;
    launch(7, 0);
    finish_test(7);
    if ({mbist_test_memory_valid_o,mbist_out_of_repair_o,mbist_test_error_sbk_o} !== {2'b10,64'd0})
      $fatal(1, "restart after reset");
    inject_final_read = 1;
    launch(7, 0);
    finish_test(7);
    if ({mbist_test_memory_valid_o,mbist_out_of_repair_o,mbist_test_error_sbk_o} !== {2'b00,64'h85})
      $fatal(1, "last read missing from final result");
    // Consecutive writes still select and update different Macro registers.
    mbist_macro_id_i = 0;
    mbist_test_red_sbk_i = 64'h123456789abcdef0;
    mbist_repair_we_i = 1;
    @(negedge clock);
    if (dut.g_macro[0].u_macro.repair_config !== 64'h123456789abcdef0)
      $fatal(1, "first back-to-back repair write");
    if (mbist_repair_done_o !== 8'h00) $fatal(1, "first repair done early");
    mbist_macro_id_i = 1;
    mbist_test_red_sbk_i = 64'hfedcba9876543210;
    @(negedge clock);
    mbist_repair_we_i = 0;
    if (dut.g_macro[1].u_macro.repair_config !== 64'hfedcba9876543210 ||
        dut.g_macro[0].u_macro.repair_config !== 64'h123456789abcdef0)
      $fatal(1, "second back-to-back repair write");
    repeat (2) @(negedge clock);
    if (mbist_repair_done_o !== 8'h01) $fatal(1, "first repair done timing");
    @(negedge clock);
    if (mbist_repair_done_o !== 8'h03) $fatal(1, "second repair done timing");
    // A newer write to the same Macro supersedes its pending completion.
    mbist_macro_id_i = 0;
    mbist_repair_we_i = 1;
    mbist_test_red_sbk_i = 64'h1111222233334444;
    @(negedge clock);
    if (mbist_repair_done_o !== 8'h02) $fatal(1, "rewrite did not clear done bit");
    mbist_test_red_sbk_i = 64'h5555666677778888;
    @(negedge clock);
    mbist_repair_we_i = 0;
    repeat (2) begin
      @(negedge clock);
      if (mbist_repair_done_o !== 8'h02) $fatal(1, "stale repair completion");
    end
    @(negedge clock);
    if (mbist_repair_done_o !== 8'h03 ||
        dut.g_macro[0].u_macro.repair_config !== 64'h5555666677778888)
      $fatal(1, "latest repair completion missing");
    reset_n = 0;
    #1;
    if ({mbist_test_done_o, mbist_test_busy_o, mbist_test_memory_valid_o,
         mbist_out_of_repair_o, mbist_test_error_sbk_o, mbist_repair_done_o,
         dut.timing_config_q, dut.waen_q, dut.raen_q,
         dut.g_macro[0].u_macro.repair_config, dut.g_macro[1].u_macro.repair_config} !== '0)
      $fatal(1, "system reset did not clear completed MBIST and configuration state");
    $display("PASS cluster MBIST gating=%d compute latency=%d", USE_CLOCK_GATING, after_latency);
    $finish;
  end
`ifdef CLUSTER_FSDB
  initial begin
    string fsdb_file;
    if (!$value$plusargs("FSDB_FILE=%s", fsdb_file)) fsdb_file = "tb_ClusterMbist.fsdb";
    $fsdbDumpfile(fsdb_file);
    $fsdbDumpvars(0, tb_ClusterMbist, "+all");
  end
`endif
endmodule
