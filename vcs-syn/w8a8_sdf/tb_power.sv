`timescale 1ns / 1ps
// Independent operand/whole-job oracle and cycle assertions for the three ports.
module tb_power;
  import cluster_pkg::*;
  logic clock = 0, reset_n = 0;
  always #2 clock = ~clock;
  cluster_ctrl_t cmd_i = '0;
  logic cmd_valid_i = 0, weight_valid_i = 0, act_valid_i = 0;
  logic [7:0] weight_raddr_i = 0;
  logic [1023:0] act_data_i = 0;
  wire cmd_ready_o, weight_ready_o, act_ready_o;
  logic sram_cs_en = 0, sram_wr_en = 0, sram_macro_group = 0;
  logic [1:0] sram_bank_sel = 0;
  logic [7:0] sram_row_addr = 0;
  logic [3:0] sram_wmask = 0;
  logic [1023:0] sram_wrdata = 0;
  wire [1023:0] sram_rd_data, raw_psum;
  wire sram_rd_valid;
  wire [31:0] psum_valid;
  cluster_top dut (
    .rstn_config(reset_n),
    .timing_config_i(8'b0), .waen_i(1'b0), .raen_i(1'b0),
    .mbist_macro_id_i(3'b0), .mbist_test_red_sbk_i(64'b0), .mbist_repair_we_i(1'b0), .mbist_test_memory_start_i(1'b0),
    // .mbist_repair_done_i(),  // Temporarily disabled.
    .mbist_repair_done_o(),
    .mbist_test_error_sbk_o(), .mbist_test_done_o(), .mbist_test_busy_o(),
    .mbist_test_memory_valid_o(), .mbist_out_of_repair_o(),
    .clock(clock), .reset_n(reset_n), .cmd_i(cmd_i),
    .cmd_valid_i(cmd_valid_i), .cmd_ready_o(cmd_ready_o),
    .weight_raddr_i(weight_raddr_i), .weight_valid_i(weight_valid_i), .weight_ready_o(weight_ready_o),
    .act_data_i(act_data_i), .act_valid_i(act_valid_i), .act_ready_o(act_ready_o),
    .sram_cs_en(sram_cs_en), .sram_wr_en(sram_wr_en), .sram_macro_group(sram_macro_group),
    .sram_bank_sel(sram_bank_sel), .sram_row_addr(sram_row_addr), .sram_wmask(sram_wmask),
    .sram_wrdata(sram_wrdata), .sram_rd_data(sram_rd_data), .sram_rd_valid(sram_rd_valid),
    .raw_psum(raw_psum), .psum_valid(psum_valid)
  );
  initial begin
    $display("SDF begin: tb_power.dut MAXIMUM");
    $sdf_annotate("cluster_top.syn.sdf", dut, , "sdf_annotate.log", "MAXIMUM");
    $display("SDF end: tb_power.dut MAXIMUM");
  end
  localparam int JOBS=1024, QUEUE=8192;
  cluster_ctrl_t configs[JOBS];
  int jobs, precision, pattern, results, accepted, target_results;
  longint signed expected[32][QUEUE];
  int head[32], tail[32], expected_job[32][QUEUE], expected_context[32][QUEUE];
  int dw_width=0;
  bit measuring;
  longint read_events;
  realtime start_ns, end_ns;
  string fsdb_path;
  int range_file, issue_cycles, expected_issues;
  bit issuing;
  realtime segment_start;
  longint segment_reads;
  always @(posedge clock) if (measuring) begin
    if ((|dut.ren) === 1'b1) begin
      if (!issuing) begin
        segment_start=$realtime;
        segment_reads=read_events;
      end
      issuing=1;
      issue_cycles++;
    end else if (issuing) begin
      $fdisplay(range_file,"%0.3f %0.3f %0d",segment_start,$realtime,read_events-segment_reads);
      issuing=0;
    end
  end
  function automatic int address(int job, int kt, int cx);
    return (job + kt + cx) % 256;
  endfunction
  `include "include/cluster_channel_driver.svh"
  function automatic int wb(int p);
    case (p)
      0, 1: return 2;
      2, 3, 4: return 4;
      default: return 8;
    endcase
  endfunction
  function automatic int ab(int p);
    case (p)
      0, 2: return 4;
      1, 3, 5: return 8;
      default: return 16;
    endcase
  endfunction
  function automatic int contexts(cluster_ctrl_t c);
    return c.cim_ws_cnt > 1 ? int'(c.cim_ws_cnt) : int'(c.cim_as_cnt);
  endfunction
  function automatic int first_leaf(logic [6:0] split, int m);
    int first, size, node;
    first = 0;
    size  = 8;
    node  = 0;
    while (size > 1 && split[node]) begin
      size /= 2;
      if (m >= first + size) begin
        first += size;
        node = 2 * node + 2;
      end else node = 2 * node + 1;
    end
    return first;
  endfunction
  function automatic int group_of(logic [6:0] split, int m);
    int g;
    g = 0;
    for (int n = 1; n <= m; n++) if (first_leaf(split, n) != first_leaf(split, n - 1)) g++;
    return g;
  endfunction
  function automatic int span(logic [6:0] split, int m);
    int n;
    n = 0;
    for (int j = 0; j < 8; j++) if (first_leaf(split, j) == first_leaf(split, m)) n++;
    return n;
  endfunction
  function automatic bit contributes(cluster_ctrl_t cfg, int m, int c);
    for (int width = 1; width <= span(cfg.cim_reduce_split_mask, m); width *= 2)
    if (!cfg.cim_macro_oc_mask[4*((m/width)*width)+c]) return 0;
    return 1;
  endfunction
  function automatic int row_byte(int addr, int m, int c, int j);
    return (addr * 17 + m * 13 + c * 7 + j * 3 + 1) & 255;
  endfunction
  function automatic int activation(int job, int kt, int cx, int k, bit sign_en);
    int v, limit;
    if (dw_width != 0) begin
      limit = 1 << ab(int'(configs[job].cim_precision));
      v = (job*43 + kt*17 + cx*31 + (k%32)*13 + (k/32)*7 + k*k*3) % limit;
      return sign_en && v >= limit/2 ? v-limit : v;
    end
    limit = ab(int'(configs[job].cim_precision)) == 4 ? 15 : 63;
    v = (job * 11 + kt * 5 + cx * 13 + k * 3) % limit;
    return sign_en ? v - limit / 2 : v;
  endfunction
  function automatic logic [1023:0] make_plane(int job, int kt, int cx, int ph);
    logic [1023:0] data;
    for (int k = 0; k < 256; k++) data[4*k+:4] = 4'(activation(job, kt, cx, k, configs[job].cim_signed_en) >> (4 * ph));
    return data;
  endfunction
  task automatic expect_job(int job, cluster_ctrl_t cfg);
    longint signed value[32], w, a;
    bit mask[32];
    int width, kr, l, addr, slot;
    width = wb(int'(cfg.cim_precision));
    kr = 256 / width;
    for (int cx = 0; cx < contexts(cfg); cx++) begin
      for (int i = 0; i < 32; i++) begin
        value[i] = 0;
        mask[i]  = 0;
      end
      for (int kt = 0; kt < int'(cfg.cim_os_cnt); kt++)
      for (int m = 0; m < 8; m++)
      for (int c = 0; c < 4; c++)
      if (cfg.cim_macro_en_mask[m] && contributes(cfg, m, c)) begin
        l = 4 * group_of(cfg.cim_reduce_split_mask, m) + c;
        mask[l] = 1;
        addr = address(job, kt, cfg.cim_as_cnt > 1 ? cx : 0);
        slot = int'(cfg.cim_act_slot_sel[3*m+:3]);
        for (int k = 0; k < kr; k++) begin
          w = (row_byte(addr, m, c, k * width / 8) >> ((k * width) % 8)) & ((1 << width) - 1);
          if (cfg.cim_signed_en && w >= (1 << (width - 1))) w -= 1 << width;
          a = activation(job, kt, cfg.cim_as_cnt > 1 ? 0 : cx, slot * kr + k, cfg.cim_signed_en);
          value[l] += w * a;
        end
      end
      for (int l = 0; l < 32; l++)
      if (mask[l]) begin
        if (tail[l] - head[l] >= QUEUE) $fatal(1, "CHANNELS: oracle queue overflow");
        expected[l][tail[l]%QUEUE] = value[l];
        expected_job[l][tail[l]%QUEUE] = job;
        expected_context[l][tail[l]%QUEUE] = cx;
        tail[l]++;
      end
    end
  endtask
  always @(posedge clock) if (measuring) begin
    if (cmd_valid_i && cmd_ready_o) accepted++;
    if ($isunknown(psum_valid)) $fatal(1,"Unknown valid mask");
    for (int lane=0; lane<32; lane++) if (psum_valid[lane]) begin
      if (head[lane]>=tail[lane] || raw_psum[32*lane+:32] !== expected[lane][head[lane]][31:0])
        $fatal(1,"Mismatch lane=%0d index=%0d got=%h expected=%h",lane,head[lane],raw_psum[32*lane+:32],expected[lane][head[lane]]);
      head[lane]++;
      results++;
      if (results == target_results) end_ns=$realtime;
    end
  end
  initial begin
    cluster_ctrl_t cfg;
    int nmacro, os, ws, ac, fd;
    if (!$value$plusargs("P=%d",precision) || !(precision inside {0,2,3,5,6}) ||
        !$value$plusargs("CASE=%d",pattern) || !(pattern inside {[0:4]})) $fatal;
    case (pattern)
      0: begin jobs=2; ws=1; ac=1; os=511; end
      1: begin jobs=64; ws=64; ac=1; os=1; end
      2: begin jobs=1024; ws=1; ac=1; os=1; end
      3: begin jobs=128; ws=16; ac=1; os=32; end
      4: begin jobs=128; ws=1; ac=16; os=32; end
    endcase
    cfg='0;
    cfg.cim_precision=precision;
    cfg.cim_signed_en=1;
    cfg.cim_ws_cnt=ws;
    cfg.cim_as_cnt=ac;
    cfg.cim_macro_oc_mask='1;
    nmacro=wb(precision)<4 ? wb(precision) : 4;
    for(int m=0;m<nmacro;m++) begin
      cfg.cim_macro_en_mask[m]=1;
      cfg.cim_act_slot_sel[3*m+:3]=3'(m);
    end
    for(int j=0;j<jobs;j++) begin
      cfg.cim_os_cnt=(pattern==0 && j==1) ? 128 : os;
      configs[j]=cfg;
      expected_issues+=int'(cfg.cim_os_cnt)*contexts(cfg)*ab(precision)/4;
      expect_job(j,cfg);
    end
    for(int l=0;l<32;l++) target_results+=tail[l];
    repeat(4) @(negedge clock);
    reset_n=1;
    for(int a=0;a<256;a++) for(int m=0;m<nmacro;m++) begin
      sram_cs_en=1; sram_wr_en=1;
      sram_macro_group=m/4; sram_bank_sel=m%4; sram_row_addr=a;
      for(int c=0;c<4;c++) for(int j=0;j<32;j++)
        sram_wrdata[256*c+8*j+:8]=8'(row_byte(a,m,c,j));
      @(negedge clock);
    end
    sram_cs_en=0; sram_wr_en=0;
    repeat(4) @(negedge clock);
    start_ns=$realtime;
    range_file=$fopen("issue_windows.txt","w");
    measuring=1;
    if (!$value$plusargs("FSDB=%s", fsdb_path)) fsdb_path="compute.fsdb";
    $fsdbDumpfile(fsdb_path);
    $fsdbDumpvars(0,tb_power.dut);
    fork
      for(int j=0;j<jobs;j++) channel_cmd(configs[j]);
      for(int j=0;j<jobs;j++) for(int t=0;t<int'(configs[j].cim_os_cnt);t++)
        for(int c=0;c<ac;c++) channel_weight(8'(address(j,t,c)));
      for(int j=0;j<jobs;j++) for(int t=0;t<int'(configs[j].cim_os_cnt);t++)
        for(int c=0;c<ws;c++) for(int ph=0;ph<ab(precision)/4;ph++)
          channel_act(make_plane(j,t,c,ph));
    join
    while (results < target_results || issue_cycles < expected_issues) @(negedge clock);
    repeat(8) @(negedge clock);
    if (results!=target_results || accepted!=jobs || !read_events || issue_cycles!=expected_issues)
      $fatal(1,"Incomplete workload: issues %0d/%0d",issue_cycles,expected_issues);
    $fclose(range_file);
    fd=$fopen("window.txt","w");
    $fdisplay(fd,"%0.3f %0.3f %0d %0d %0d",start_ns,end_ns,read_events,accepted,results);
    $fclose(fd);
    $display("PASS gate case=%0d precision=%0d commands=%0d outputs=%0d reads=%0d",pattern,precision,accepted,results,read_events);
    $finish;
  end
  initial begin repeat(600000) @(posedge clock); $fatal(1,"Watchdog"); end
endmodule
module read_counter(input logic CK,CEN,WEN);
  always @(posedge CK) if(tb_power.measuring && tb_power.end_ns==0) begin
    if($isunknown(CEN) || (!CEN && $isunknown(WEN))) $fatal(1,"Unknown SRAM controls at %m");
    if(!CEN && WEN) begin
      #0.001;
      tb_power.read_events++;
    end
  end
endmodule
bind hdsram256w512btop read_counter count_reads(.*);
