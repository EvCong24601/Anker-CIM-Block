`timescale 1ns / 1ps
// Ellipses = combinational reduction logic; t1..t6 = FORWARDING DFFs.
// Terminal results are tapped BEFORE these DFFs. No root/output/alignment DFF.
module ClusterReduceTree #(
  parameter bit USE_CLOCK_GATING = 1,
  parameter bit ALIGNED_TAP_VALID = 0
) (
  input logic clock,
  input logic reset_n,
  input logic early_valid_i,
  input logic [6:0] early_split_i,
  input logic [7:0] early_en_i,
  input logic [31:0] early_oc_i,
  input logic valid_i,
  input logic [6:0] split_i,
  input logic [7:0] en_i,
  input logic [31:0] oc_i,
  input logic [575:0] macro_data_i,
  output logic [2:0] tap_valid_o,
  output logic [31:0] tap_mask_o[0:2],
  output logic [671:0] tap_data_o[0:2]
);
  import cluster_pkg::*;
  `include "cluster_func.sv"
  typedef struct packed {
    logic valid;
    logic [6:0] split;
    logic [7:0] en;
    logic [31:0] oc;
  } ctrl_t;
  ctrl_t early_ctrl, c0, c1, c2;
  ctrl_t source_ctrl[0:6];
  // Each stage decodes its OWN aligned control. No sharing across time.
  ctrl_t decode_ctrl[0:2];  // early, c0, c1
  logic leaf_live[0:2][0:7][0:3];
  logic pair_live[0:2][0:3][0:3];
  logic quad_live[0:2][0:1][0:3];
  logic node_live[0:2][0:6][0:3];
  logic node_sum_q[0:6][0:3];
  logic node_left_only_q[0:6][0:3], node_right_only_q[0:6][0:3];
  logic [31:0] decode_demand[0:2];
  logic [3:0] decode_forward[0:2][0:6];
  // Sources 0..7 are Macro leaves, 8..14 are reduction nodes 0..6.
  logic [14:0] tap_select[0:2][0:7], tap_select_q[0:2][0:7];
  logic [31:0] tap_lanes[0:2], tap_lanes_q[0:2];
  wire signed [20:0] tap_source[0:14][0:3];
  logic [3:0] cg_channel_req[1:6];
  wire signed [20:0] forward_q[1:6][0:3];
  logic signed [20:0] left_data[0:6][0:3], right_data[0:6][0:3];
  wire signed  [20:0] node_adder[0:6][0:3];
  logic signed [20:0] node_value[0:6][0:3];
  // Gating and forwarding monitors are simulation-only observations.
`ifndef SYNTHESIS
  int unsigned gated_checks[0:6], active_edges[0:6];
  int unsigned terminal_writes[0:2];
  int unsigned downstream_hold_checks[0:2];
`endif

  function automatic int start_of(input int n);
    return n == 0 ? 0 : n < 3 ? (n - 1) * 4 : (n - 3) * 2;
  endfunction
  function automatic int size_of(input int n);
    return n == 0 ? 8 : n < 3 ? 4 : 2;
  endfunction
  // Every merge inherits the fixed leftmost Macro's OC mask, even when
  // that Macro is disabled. A masked child must not expose stale DFF data.
  function automatic bit subtree_live(input ctrl_t ctrl, input int first, input int count, input int c);
    if (count >= 2 && !ctrl.oc[4*first+c]) return 0;
    for (int m = 0; m < 8; m++)
    if (m >= first && m < first + count && ctrl.en[m] && ctrl.oc[4*m+c]) begin
      if (count >= 4 && !ctrl.oc[4*((m/2)*2)+c]) continue;
      if (count >= 8 && !ctrl.oc[4*((m/4)*4)+c]) continue;
      return 1;
    end
    return 0;
  endfunction
  function automatic bit side_live(input ctrl_t ctrl, input int n, input int c, input int side);
    int count;
    count = size_of(n) / 2;
    return subtree_live(ctrl, start_of(n) + side * count, count, c);
  endfunction
  function automatic logic [3:0] forward_mask(input ctrl_t ctrl, input int n);
    logic [3:0] result;
    bit continue_up;
    result = '0;
    // Propagate consumer demand through every ancestor up to the endpoint.
    // A blocked parent keeps its child forwarding outputs held.
    // Gate the RESULT DFF if this subtree terminates here. A terminal pair
    // leaves t3..t6 closed while its combinational result goes to the buffer.
    continue_up = n < 3 ? !ctrl.split[0] : !ctrl.split[1+(n-3)/2];
    if (ctrl.valid && !ctrl.split[n] && continue_up)
      for (int c = 0; c < 4; c++)
      result[c] = subtree_live(ctrl, start_of(n), size_of(n), c) &&
        merge_contributes(ctrl.split, ctrl.oc, start_of(n), c);
    return result;
  endfunction
  function automatic int span(input logic [6:0] split, input int first);
    int count;
    count = 0;
    for (int m = 0; m < 8; m++) if (m >= first && first_leaf(split, m) == first) count++;
    return count;
  endfunction

  always_comb begin
    early_ctrl = '{early_valid_i, early_split_i, early_en_i, early_oc_i};
    c0 = '{valid_i, split_i, en_i, oc_i};
    decode_ctrl[0] = early_ctrl;
    decode_ctrl[1] = c0;
    decode_ctrl[2] = c1;
    for (int stage = 0; stage < 3; stage++) begin
      for (int m = 0; m < 8; m++)
      for (int c = 0; c < 4; c++) begin
        leaf_live[stage][m][c] = decode_ctrl[stage].en[m] && decode_ctrl[stage].oc[4*m+c];
        decode_demand[stage][4*m+c] = merge_contributes(
            decode_ctrl[stage].split, decode_ctrl[stage].oc, m, c);
      end
      for (int c = 0; c < 4; c++) begin
        for (int pair = 0; pair < 4; pair++) begin
          pair_live[stage][pair][c] = decode_ctrl[stage].oc[8*pair+c] &&
              (leaf_live[stage][2*pair][c] || leaf_live[stage][2*pair+1][c]);
          node_live[stage][3+pair][c] = pair_live[stage][pair][c];
        end
        for (int quad = 0; quad < 2; quad++) begin
          quad_live[stage][quad][c] = decode_ctrl[stage].oc[16*quad+c] &&
              (pair_live[stage][2*quad][c] || pair_live[stage][2*quad+1][c]);
          node_live[stage][1+quad][c] = quad_live[stage][quad][c];
        end
        node_live[stage][0][c] = decode_ctrl[stage].oc[c] &&
            (quad_live[stage][0][c] || quad_live[stage][1][c]);
      end
      for (int n = 0; n < 7; n++) begin
        decode_forward[stage][n] = '0;
        if (decode_ctrl[stage].valid && !decode_ctrl[stage].split[n] &&
            (n < 3 ? !decode_ctrl[stage].split[0] : !decode_ctrl[stage].split[1+(n-3)/2]))
          for (int c = 0; c < 4; c++)
            decode_forward[stage][n][c] = node_live[stage][n][c] &&
                decode_demand[stage][4*start_of(n)+c];
      end
    end
    for (int n = 0; n < 7; n++) begin
      source_ctrl[n] = n == 0 ? c2 : n < 3 ? c1 : c0;
      for (int c = 0; c < 4; c++) begin
        if (n == 0) begin
          left_data[n][c]  = forward_q[1][c];
          right_data[n][c] = forward_q[2][c];
        end else if (n < 3) begin
          left_data[n][c]  = forward_q[3+2*(n-1)][c];
          right_data[n][c] = forward_q[4+2*(n-1)][c];
        end else begin
          left_data[n][c]  = $signed(macro_data_i[72*(2*(n-3))+18*c+:18]);
          right_data[n][c] = $signed(macro_data_i[72*(2*(n-3)+1)+18*c+:18]);
        end
      end
    end
  end
  for (genvar n = 0; n < 7; n++) begin : g_operand_control
    localparam int STAGE = n == 0 ? 2 : n < 3 ? 1 : 0;
    for (genvar c = 0; c < 4; c++) begin : g_oc
      wire left_live, right_live, forward_use;
      logic terminal_use;
      if (n == 0) begin : g_root
        assign left_live = quad_live[STAGE][0][c];
        assign right_live = quad_live[STAGE][1][c];
      end else if (n < 3) begin : g_quad
        assign left_live = pair_live[STAGE][2*(n-1)][c];
        assign right_live = pair_live[STAGE][2*(n-1)+1][c];
      end else begin : g_pair
        assign left_live = leaf_live[STAGE][2*(n-3)][c];
        assign right_live = leaf_live[STAGE][2*(n-3)+1][c];
      end
      assign forward_use = n != 0 && decode_forward[STAGE][n][c];
      always_comb begin
        terminal_use = 1'b0;
        for (int g = 0; g < 8; g++)
          terminal_use |= tap_select[STAGE][g][8+n] && tap_lanes[STAGE][4*g+c];
      end
      // Terminal consumers use the current value even when the forwarding
      // DFF clock is closed. Register the three data selects with the route.
      wire needed = terminal_use || forward_use;
      always_ff @(posedge clock or negedge reset_n) begin
        if (!reset_n) begin
          node_sum_q[n][c] <= 1'b0;
          node_left_only_q[n][c] <= 1'b0;
          node_right_only_q[n][c] <= 1'b0;
        end else begin
          node_sum_q[n][c] <= needed && left_live && right_live;
          node_left_only_q[n][c] <= needed && left_live && !right_live;
          node_right_only_q[n][c] <= needed && !left_live && right_live;
        end
      end
    end
  end
  for (genvar n = 0; n < 7; n++) begin : g_logic
    localparam int W = n == 0 ? 21 : n < 3 ? 20 : 19;
    wire signed [W - 2:0] lhs[0:3], rhs[0:3];
    wire signed [W - 1:0] sum[0:3];
    for (genvar c = 0; c < 4; c++) begin : g_oc
      assign lhs[c] = node_sum_q[n][c] ? (W-1)'(left_data[n][c]) : '0;
      assign rhs[c] = node_sum_q[n][c] ? (W-1)'(right_data[n][c]) : '0;
      assign sum[c] = $signed({lhs[c][W-2], lhs[c]}) + $signed({rhs[c][W-2], rhs[c]});
      assign node_adder[n][c] = sum[c];
      assign node_value[n][c] = node_adder[n][c] |
        (left_data[n][c] & {21{node_left_only_q[n][c]}}) |
        (right_data[n][c] & {21{node_right_only_q[n][c]}});
    end
  end

  // ICG enable is explicitly registered ONE edge before its forwarding DFF:
  // t3..t6 request at Cq+1, capture at Cq+2; t1/t2 request at Cq+2,
  // capture at Cq+3. Root writes the existing destination buffer at Cq+4.
  always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
      c1 <= '0;
      c2 <= '0;
      for (int n = 1; n < 7; n++) cg_channel_req[n] <= '0;
    end else begin
      c1 <= c0;
      c2 <= c1;
      for (int n = 1; n < 7; n++) begin
        cg_channel_req[n] <= decode_forward[n < 3 ? 1 : 0][n];
      end
    end
  end
  for (genvar n = 1; n < 7; n++) begin : g_forward
    localparam int W = n < 3 ? 20 : 19;
    logic signed [W - 1:0] result_q[0:3];
    wire [3:0] oc_clock;
    for (genvar c = 0; c < 4; c++) begin : g_oc_clock
      MacroClockGate #(
        .ENABLE_GATING(USE_CLOCK_GATING)
      ) u_clock_gate (
        .clock(clock),
        .enable(cg_channel_req[n][c]),
        .gated_clock(oc_clock[c])
      );
      assign forward_q[n][c] = result_q[c];
      always_ff @(posedge oc_clock[c] or negedge reset_n)
        if (!reset_n) result_q[c] <= '0;
        else if (cg_channel_req[n][c]) result_q[c] <= node_value[n][c];
    end
`ifndef SYNTHESIS
    initial begin
      gated_checks[n] = 0;
      active_edges[n] = 0;
    end
    always @(posedge clock) begin : check_gating
      logic [3:0] sampled_req;
      logic signed [W - 1:0] saved[0:3];
      sampled_req = cg_channel_req[n];
      for (int c = 0; c < 4; c++) saved[c] = result_q[c];
      if (reset_n) begin
        if (sampled_req != forward_mask(source_ctrl[n], n))
          $fatal(1, "Forward node %0d enable not predicted one cycle ahead", n);
        if (|sampled_req) active_edges[n]++;
        #1;
        if (reset_n && oc_clock !== (USE_CLOCK_GATING ? sampled_req : 4'hf))
          $fatal(1, "ICG pulse mismatch node %0d", n);
        if (reset_n)
          for (int c = 0; c < 4; c++)
          if (!sampled_req[c]) begin
            if (result_q[c] !== saved[c]) $fatal(1, "Gated forwarding DFF t%0d OC%0d changed", n, c);
            gated_checks[n]++;
          end
      end
    end
`endif
  end

  // Decode each tap using its own preceding tag. Capture the route at the
  // same edge as its data becomes available, including the shallow Macro tap.
  always_comb begin : decode_terminal_routes
    ctrl_t ctrl;
    int width, g, n, source;
    width = 0;
    g = 0;
    n = 0;
    source = 0;
    for (int stage = 0; stage < 3; stage++) begin
      ctrl = decode_ctrl[stage];
      tap_lanes[stage] = '0;
      for (int group = 0; group < 8; group++) tap_select[stage][group] = '0;
      if (ctrl.valid)
        for (int m = 0; m < 8; m++)
        if (first_leaf(ctrl.split, m) == m) begin
          width = span(ctrl.split, m);
          g = group_of(ctrl.split, m);
          if ((stage == 0 && width <= 2) || (stage == 1 && width == 4) || (stage == 2 && width == 8)) begin
            n = width == 2 ? 3 + m / 2 : width == 4 ? 1 + m / 4 : 0;
            source = width == 1 ? m : 8 + n;
            tap_select[stage][g][source] = 1;
            for (int c = 0; c < 4; c++)
              tap_lanes[stage][4*g+c] = width == 1 ? leaf_live[stage][m][c] : node_live[stage][n][c];
          end
        end
    end
  end
  for (genvar stage = 0; stage < 3; stage++) begin : g_terminal_route
    wire current_valid = stage == 0 ? valid_i : stage == 1 ? c1.valid : c2.valid;
    always_ff @(posedge clock or negedge reset_n) begin
      if (!reset_n) begin
        tap_lanes_q[stage] <= '0;
        for (int group = 0; group < 8; group++) tap_select_q[stage][group] <= '0;
      end else begin
        tap_lanes_q[stage] <= tap_lanes[stage];
        for (int group = 0; group < 8; group++) tap_select_q[stage][group] <= tap_select[stage][group];
      end
    end
    if (ALIGNED_TAP_VALID) begin : g_aligned_valid
      logic tap_valid_q;
      always_ff @(posedge clock or negedge reset_n)
        if (!reset_n) tap_valid_q <= 1'b0;
        else tap_valid_q <= |tap_lanes[stage];
      assign tap_mask_o[stage] = tap_lanes_q[stage];
      assign tap_valid_o[stage] = tap_valid_q;
`ifndef SYNTHESIS
      always @(posedge clock)
        if (reset_n && !current_valid && tap_valid_q)
          $fatal(1, "Early terminal route outlived its valid tag at tap %0d", stage);
`endif
    end else begin : g_current_valid
      assign tap_mask_o[stage] = tap_lanes_q[stage] & {32{current_valid}};
      assign tap_valid_o[stage] = |tap_mask_o[stage];
    end
    // Data still goes directly from the Macro/adder to the existing tap receiver.
    always_comb begin : terminal_data
      logic [20:0] selected;
      for (int group = 0; group < 8; group++)
        for (int c = 0; c < 4; c++) begin
          selected = '0;
          for (int source = 0; source < 15; source++)
            selected |= tap_source[source][c] & {21{tap_select_q[stage][group][source]}};
          tap_data_o[stage][21*(4*group+c)+:21] = selected & {21{tap_mask_o[stage][4*group+c]}};
        end
    end
  end
  for (genvar source = 0; source < 15; source++) begin : g_tap_source
    for (genvar c = 0; c < 4; c++) begin : g_oc
      if (source < 8) assign tap_source[source][c] = 21'($signed(macro_data_i[72*source+18*c+:18]));
      else assign tap_source[source][c] = node_value[source-8][c];
    end
  end
`ifndef SYNTHESIS
  initial begin
    gated_checks[0] = 0;
    active_edges[0] = 0;
    for (int stage = 0; stage < 3; stage++) begin
      terminal_writes[stage] = 0;
      downstream_hold_checks[stage] = 0;
    end
  end
  always @(posedge clock) begin : check_downstream
    logic [3:0] changed_inputs[0:2];
    logic [3:0] sum_enabled[0:2];
    logic signed [20:0] saved_sum[0:2][0:3];
    if (reset_n) begin
      for (int stage = 0; stage < 3; stage++) begin
        if (tap_valid_o[stage]) terminal_writes[stage]++;
        changed_inputs[stage] = stage == 0 ? cg_channel_req[1] | cg_channel_req[2] :
          cg_channel_req[3 + 2 * (stage - 1)] | cg_channel_req[4 + 2 * (stage - 1)];
        for (int c = 0; c < 4; c++) begin
          saved_sum[stage][c] = node_adder[stage][c];
          sum_enabled[stage][c] = node_sum_q[stage][c];
        end
      end
      #1;
      if (reset_n)
        for (int n = 0; n < 3; n++)
        for (int c = 0; c < 4; c++)
        if (!changed_inputs[n][c] && sum_enabled[n][c] == node_sum_q[n][c]) begin
          if (node_adder[n][c] !== saved_sum[n][c]) $fatal(1, "Downstream adder t%0d toggled behind closed DFFs", n);
          downstream_hold_checks[n]++;
        end
      if (reset_n)
        for (int n = 0; n < 7; n++)
        for (int c = 0; c < 4; c++)
          if (!node_sum_q[n][c] && node_adder[n][c] !== '0)
            $fatal(1, "Unused reduction adder t%0d OC%0d is not isolated", n, c);
    end
  end
`endif
endmodule
