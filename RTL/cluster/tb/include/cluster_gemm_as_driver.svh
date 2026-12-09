`include "include/cluster_channel_driver.svh"
task automatic load_as_gemm_os1_ws32_w8a16_vectors();
  int fd, status, k0, n0;
  longint signed dot, weight_sum;
  if (!$value$plusargs("GEMM_DATA_DIR=%s", data_dir)) $fatal(1, "AS GEMM: require +GEMM_DATA_DIR=PATH");
  $readmemh({data_dir, "/x_q.hex"}, x_q);
  $readmemh({data_dir, "/w_q.hex"}, w_q);
  $readmemh({data_dir, "/raw_golden.hex"}, raw_golden);
  $readmemh({data_dir, "/weight_rows.hex"}, weight_rows);
  $readmemh({data_dir, "/act_planes.hex"}, act_planes);
  $readmemh({data_dir, "/psum_history_golden.hex"}, history_golden);
  for (int m = 0; m < M; m++)
    for (int n = 0; n < N; n++) begin
      dot = 0;
      weight_sum = 0;
      for (int k = 0; k < K; k++) begin
        dot += longint'($signed(x_q[m*K+k])) * longint'($signed(w_q[k*N+n]));
        weight_sum += longint'($signed(w_q[k*N+n]));
      end
      if (raw_golden[m*N+n] !== 32'(dot)) $fatal(1, "AS GEMM: unpacked matrix golden mismatch m=%0d n=%0d", m, n);
    end
  for (int tile = 0; tile < OS; tile++)
    for (int cx = 0; cx < AS; cx++)
      for (int macro = 0; macro < 8; macro++) begin
        k0 = tile * 256 + macro * 32;
        n0 = cx * 4;
        for (int oc = 0; oc < 4; oc++)
        for (int j = 0; j < 32; j++)
        if (weight_rows[(tile*AS+cx)*8+macro][256*oc+8*j+:8] !== w_q[(k0+j)*N+n0+oc])
          $fatal(1, "AS GEMM: weight packing mismatch tile=%0d ctx=%0d macro=%0d", tile, cx, macro);
      end
  for (int m = 0; m < M; m++)
    for (int tile = 0; tile < OS; tile++)
      for (int ph = 0; ph < 4; ph++)
        for (int j = 0; j < 256; j++)
          if (act_planes[(m*OS+tile)*4+ph][4*j+:4] !== x_q[m*K+tile*256+j][4*ph+:4])
            $fatal(1, "AS GEMM: ACT packing mismatch m=%0d tile=%0d slice=%0d", m, tile, ph);
endtask

task automatic load_as_weights();
  logic [1023:0] group_data;
  for (int access = 0; access < 2; access++)
    for (int row = 0; row < OS * AS; row++)
      for (int group = 0; group < 2; group++)
        for (int oc = 0; oc < 4; oc++) begin
          for (int lane = 0; lane < 4; lane++)
            group_data[256*lane+:256] = weight_rows[8*row+4*group+lane][256*oc+:256];
          @(negedge clock);
          sram_cs_en = 1;
          sram_wr_en = access == 0;
          sram_macro_group = 1'(group);
          sram_bank_sel = 2'(oc);
          sram_row_addr = BASE_ADDR + 8'(row);
          sram_wmask = 4'b0000;
          sram_wrdata = group_data;
          if (access == 0)
            $display("[WEIGHT_WRITE] time=%0.3f ns group=%0d oc=%0d address=0x%02h",
                     $realtime, group, oc, sram_row_addr);
          else begin
            @(posedge clock);
            #2ns;
            if (!sram_rd_valid || sram_rd_data !== group_data)
              $fatal(1, "AS GEMM: SRAM readback mismatch group=%0d oc=%0d row=%0d", group, oc, row);
          end
        end
  @(negedge clock);
  sram_cs_en = 0;
endtask

task automatic send_as_row(input int m);
  cluster_ctrl_t cfg;
  cfg = '0;
  cfg.cim_os_cnt = 9'(OS);
  cfg.cim_as_cnt = 9'(AS);
  cfg.cim_ws_cnt = 1;
  cfg.cim_precision = 6;
  cfg.cim_signed_en = 1;
  cfg.cim_reduce_split_mask = 0;
  cfg.cim_macro_en_mask = 8'hff;
  cfg.cim_macro_oc_mask = 32'hffffffff;
  cfg.cim_act_slot_sel = 24'hfac688;
  channel_cmd(cfg);
  fork
    begin
      for (int tile = 0; tile < OS; tile++)
      for (int cx = 0; cx < AS; cx++) channel_weight(BASE_ADDR + 8'(AS * tile + logical_context(m, cx)));
    end
    begin
      for (int tile = 0; tile < OS; tile++) for (int ph = 0; ph < 4; ph++) channel_act(act_planes[(m*OS+tile)*4+ph]);
    end
  join
  // Poison unqualified operand pins after their transfers.
  if (CHECK_SWITCH) begin
    weight_raddr_i = 8'(cycle);
    act_data_i = '1;
  end
endtask
