`include "include/cluster_channel_driver.svh"
// Read and independently unpack all matrices, packed rows and ACT slices.
task automatic load_scenario_vectors();
  int fd, status, kr, k0, n;
  longint signed dot;
  logic [7:0] wanted_weight;
  if (!$value$plusargs("GEMM_DATA_DIR=%s", data_dir)) $fatal(1, "GEMM scenario: require GEMM_DATA_DIR");
  description = {"gemm_", SCENARIO};
  if ($value$plusargs("GEMM_CASE_NAME=%s", description)) begin
  end
  fd = $fopen({data_dir, "/case_config.txt"}, "r");
  if (!fd) $fatal(1, "GEMM scenario: cannot open case config");
  status = $fscanf(
    fd,
    "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d",
    m_count,
    k_count,
    n_count,
    wb,
    ab,
    precision,
    first_macro,
    macro_count,
    split,
    en,
    slots,
    base_address,
    lane_base,
    first_raw,
    n_tiles,
    per_channel,
    act_zp
  );
  $fclose(fd);
  if (status != 17 || m_count < 1 || m_count > 16 || k_count < 1 || k_count > 256 || n_count < 1 || n_count > 8 ||
  n_tiles != (n_count + 3) / 4 || wb != wbits(
      precision
    ) || ab != abits(
      precision
    ) || macro_count != wb || lane_base != 4 * (first_macro / macro_count) || first_raw != ab / 4 + (wb == 2 ? 3 : 4))
    $fatal(1, "GEMM scenario: invalid dimensions or physical route");
  case (SCENARIO)
    "w4a16_high_group":
    if (wb != 4 || ab != 16 || m_count != 8 || k_count != 192 || n_count != 8 || first_macro != 4)
      $fatal(1, "GEMM W4A16 high-group configuration mismatch");
    "w2a8_high_group":
    if (wb != 2 || ab != 8 || m_count != 8 || k_count != 192 || n_count != 8 || first_macro != 6)
      $fatal(1, "GEMM W2A8 high-group configuration mismatch");
    "w4a16_n6_tail":
    if (wb != 4 || ab != 16 || m_count != 8 || k_count != 160 || n_count != 6)
      $fatal(1, "GEMM W4A16 N6-tail configuration mismatch");
    "w4a16_round_clip":
    if (wb != 4 || ab != 16 || m_count != 12 || k_count != 160 || n_count != 4)
      $fatal(1, "GEMM W4A16 round/clip configuration mismatch");
    default: $fatal(1, "Unknown concrete GEMM scenario");
  endcase
  phases = ab / 4;
  kr = 256 / wb;
  fd = $fopen({data_dir, "/channel_map.txt"}, "r");
  if (!fd) $fatal(1, "GEMM scenario: cannot open channel map");
  for (int tile = 0; tile < n_tiles; tile++)
    for (int c = 0; c < 4; c++) begin
      status = $fscanf(fd, "%d", n_map[tile][c]);
      if (status != 1 || n_map[tile][c] >= n_count) $fatal(1, "GEMM scenario: invalid N map");
    end
  $fclose(fd);
  $readmemh({data_dir, "/x_q.hex"}, x_q, 0, m_count * k_count - 1);
  $readmemh({data_dir, "/w_q.hex"}, w_q, 0, k_count * n_count - 1);
  $readmemh({data_dir, "/raw_golden.hex"}, raw_golden, 0, m_count * n_count - 1);
  $readmemh({data_dir, "/weight_rows.hex"}, weight_rows, 0, n_tiles * 8 - 1);
  $readmemh({data_dir, "/act_planes.hex"}, act_planes, 0, m_count * phases - 1);
  for (int m = 0; m < m_count; m++)
    for (int c = 0; c < n_count; c++) begin
      dot = 0;
      for (int k = 0; k < k_count; k++)
      dot += longint'($signed(x_q[m*k_count+k])) * longint'($signed(w_q[k*n_count+c]));
      if (raw_golden[m*n_count+c] !== 32'(dot)) $fatal(1, "GEMM scenario: independent unpacked dot product mismatch");
    end
  for (int tile = 0; tile < n_tiles; tile++)
    for (int macro = first_macro; macro < first_macro + macro_count; macro++) begin
      k0 = (macro - first_macro) * kr;
      for (int c = 0; c < 4; c++)
      for (int j = 0; j < kr; j++) begin
        n = n_map[tile][c];
        wanted_weight = 0;
        if (n >= 0 && k0 + j < k_count) wanted_weight = w_q[(k0+j)*n_count+n];
        if (((weight_rows[8 * tile + macro] >> (256 * c + wb * j)) & 1024'((1 << wb) - 1))
          !== 1024'(wanted_weight & 8'((1 << wb) - 1)))
          $fatal(1, "GEMM scenario: weight packing mismatch tile=%0d macro=%0d OC=%0d", tile, macro, c);
      end
    end
  for (int m = 0; m < m_count; m++)
    for (int ph = 0; ph < phases; ph++)
      for (int k = 0; k < 256; k++)
        if (act_planes[m*phases+ph][4*k+:4] !== ((k < k_count) ? x_q[m*k_count+k][4*ph+:4] : 4'b0))
          $fatal(1, "GEMM scenario: ACT slice or K-tail packing mismatch");
endtask

// Regular 128B WLC accesses only; no hierarchical SRAM injection.
task automatic load_scenario_weights();
  logic [1023:0] group_data;
  int macro_end;
  macro_end = first_macro + macro_count;
  for (int access = 0; access < 2; access++)
    for (int row = 0; row < n_tiles; row++)
      for (int group = first_macro / 4; 4*group < macro_end; group++)
        for (int oc = 0; oc < 4; oc++) begin
          for (int lane = 0; lane < 4; lane++)
            if (4*group+lane >= first_macro && 4*group+lane < macro_end)
              group_data[256*lane+:256] = weight_rows[8*row+4*group+lane][256*oc+:256];
            else group_data[256*lane+:256] = '0;
          @(negedge clock);
          sram_cs_en = 1;
          sram_wr_en = access == 0;
          sram_macro_group = 1'(group);
          sram_bank_sel = 2'(oc);
          sram_row_addr = 8'(base_address + row);
          for (int lane = 0; lane < 4; lane++)
            sram_wmask[lane] = 4*group+lane < first_macro || 4*group+lane >= macro_end;
          sram_wrdata = group_data;
          if (access == 0)
            $display("[WEIGHT_WRITE] time=%0.3f ns group=%0d oc=%0d address=0x%02h",
                     $realtime, group, oc, sram_row_addr);
          else begin
            @(posedge clock);
            #2ns;
            if (!sram_rd_valid) $fatal(1, "GEMM scenario: missing SRAM response");
            for (int lane = 0; lane < 4; lane++)
              if (!sram_wmask[lane] && sram_rd_data[256*lane+:256] !== group_data[256*lane+:256])
                $fatal(1, "GEMM scenario: SRAM readback mismatch group=%0d oc=%0d row=%0d lane=%0d",
                       group, oc, row, lane);
          end
        end
  @(negedge clock);
  sram_cs_en = 0;
endtask

task automatic send_scenario_tile(input int tile);
  cluster_ctrl_t cfg;
  logic [3:0] oc;
  int n;
  oc = 0;
  active_mask = 0;
  for (int c = 0; c < 4; c++) begin
    n = n_map[tile][c];
    if (n >= 0) begin
      oc[c] = 1;
      active_mask[lane_base+c] = 1;
    end
  end
  cfg = '0;
  cfg.cim_os_cnt = 1;
  cfg.cim_ws_cnt = 9'(m_count);
  cfg.cim_as_cnt = 1;
  cfg.cim_precision = 3'(precision);
  cfg.cim_signed_en = 1;
  cfg.cim_macro_en_mask = 8'(en);
  cfg.cim_reduce_split_mask = 7'(split);
  cfg.cim_macro_oc_mask = {8{oc}};
  cfg.cim_act_slot_sel = 24'(slots);
  channel_cmd(cfg);
  fork
    channel_weight(8'(base_address + tile));
    begin
      for (int m = 0; m < m_count; m++) for (int ph = 0; ph < phases; ph++) channel_act(act_planes[m*phases+ph]);
    end
  join
endtask
