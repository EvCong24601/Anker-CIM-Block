`timescale 1ns / 1ps
`default_nettype none
// Full-weight pair LUTs, W2/W4 entry CSA, and a direct W8 main-tree path.
// SRAM/mask semantics retained; input n -> CSA n+1 -> output n+2, II=1.
module SingleMacro #(
  // Functional ICG; set to 0 to use register enables on the ordinary clock.
  parameter bit USE_CLOCK_GATING = 1'b1
) (
  input  logic          clock,
  input  logic          reset_n,
  input  logic [7:0]    timing_config,
  input  logic          waen,
  input  logic          raen,
  input  logic          cim_ren,
  input  logic [ 511:0] cim_idata,
  input  logic [   7:0] cim_raddr,
  input  logic          cim_station,
  input  logic [   3:0] cim_oc_mask,
  // Consumer demand after all merge masks; standalone users tie to 4'hf.
  input  logic [   3:0] cim_result_mask,
  input  logic [   2:0] cim_precision,
  input  logic          cim_signed_en,
  input  logic [   1:0] cim_phase,
  input  logic          sram_wen,
  input  logic [   7:0] sram_waddr,
  input  logic [1023:0] sram_wdata,
  input  logic [   3:0] sram_wmask,
  input  logic          sram_ren,
  input  logic [   7:0] sram_raddr,
  input  logic [   3:0] sram_roc_mask,
  output wire  [1023:0] sram_rdata,
  output logic [  71:0] cim_odata,
  output logic          cim_odata_valid,
  output logic [   3:0] cim_odata_oc_mask,
  output logic [   1:0] cim_odata_phase,
  input  logic          mbist_select,
  input  logic          mbist_repair_we,
  input  logic [63:0]   mbist_config,
  output wire           mbist_done, mbist_busy, mbist_valid, mbist_unrepairable,
  output wire [63:0]    mbist_errors
);
  import single_macro_pkg::*;

  wire rstn_config;
  assign rstn_config = reset_n;

  logic         in_valid;  // Valid request at the input boundary.
  logic [511:0] activation_in;  // Registered ACT digits shared by all OCs.
  logic         mode_w2_in, mode_w4_in, mode_w8_in;
  logic         signed_en_in;  // Signed interpretation of weight digits.
  logic         activation_signed_in;  // Signed interpretation of this ACT digit.
  logic [  3:0] mask_in;  // Enabled OCs for this request.
  logic [  3:0] consume_in;  // Accepted OCs with a result consumer.
  logic [  1:0] phase_in;  // ACT digit phase returned with the result.
  logic csa_valid;
  logic [3:0] mask_csa,consume_csa;
  logic [1:0] phase_csa;

  wire          issue;
  wire          write_active;
  wire macro_clock, memory_clock;
  wire memory_active;
  wire sram_read_enable;
  // Drain both stages and preserve the final valid-clearing edge n+3.
  wire clock_active;
  assign issue = cim_ren && (|cim_oc_mask);
  assign write_active = sram_wen && !(&sram_wmask);
  // The selected Macro writes its repair map only when repair_we is asserted.
  // Otherwise it holds the map until reset; launch is a separate pulse.
  logic [63:0] repair_config;
  logic mbist_start;
  always_ff @(posedge clock or negedge rstn_config) begin
    if (!rstn_config) repair_config <= '0;
    else if (mbist_repair_we) repair_config <= mbist_config;
  end
  always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) mbist_start <= 0;
    else begin
      mbist_start <= 0;
      if (mbist_select) mbist_start <= 1;
    end
  end
  // Reset reaches the state elements through their asynchronous reset pins.
  // Keep it out of the memory-clock enable's combinational cone.
  assign memory_active = write_active || sram_ren || sram_read_enable ||
                         mbist_select || mbist_start || mbist_busy;
  assign clock_active = issue || in_valid || csa_valid || cim_odata_valid;
  generate
    if (USE_CLOCK_GATING) begin : g_icg
      MacroClockGate u_clock_gate (
        .clock(clock),
        .enable(clock_active),
        .gated_clock(macro_clock)
      );
      MacroClockGate u_memory_gate (
        .clock(clock),
        .enable(memory_active),
        .gated_clock(memory_clock)
      );
    end else begin : g_no_icg
      assign macro_clock  = clock;
      assign memory_clock = clock;
    end
  endgenerate

  // ACT is an input boundary, separate from control/output drain clocks.
  // Use the incoming mode for the ACT gates and register its one-hot selects
  // alongside ACT so the ACT mux, LUT and entry compressor see decoded bits.
  // Cluster supplies this request from its registered packet/scheduler state;
  // the ICG captures the enable during the low phase before the input edge.
  wire [1:0] input_weight_mode;
  assign input_weight_mode = decode_weight_mode(cim_precision);
  wire input_w2 = input_weight_mode == W_MODE_2;
  wire input_w4 = input_weight_mode == W_MODE_4;
  wire input_w8 = input_weight_mode == W_MODE_8;
  // Keep ACT and its mode stable when this issue has no result consumer.
  wire [3:0] result_request = {4{cim_ren}} & cim_oc_mask & cim_result_mask;
  wire compute_demand = |result_request;
  wire mode_clock;
  wire mode_update = compute_demand && ({input_w8, input_w4, input_w2, cim_signed_en} !=
                               {mode_w8_in, mode_w4_in, mode_w2_in, signed_en_in});
  MacroClockGate #(.ENABLE_GATING(USE_CLOCK_GATING)) u_mode_clock_gate (
    .clock(clock), .enable(mode_update), .gated_clock(mode_clock)
  );
  always_ff @(posedge mode_clock or negedge reset_n) begin
    if (!reset_n) begin
      {mode_w8_in, mode_w4_in, mode_w2_in} <= 3'b001;
      signed_en_in <= 1'b0;
    end else if (mode_update) begin
      {mode_w8_in, mode_w4_in, mode_w2_in} <= {input_w8, input_w4, input_w2};
      signed_en_in <= cim_signed_en;
    end
  end

  wire [2:0] act_capture_en = {compute_demand && input_w2, compute_demand && !input_w8, compute_demand};
  wire [2:0] act_clock;
  for (genvar bank = 0; bank < 3; bank++) begin : g_act_bank
    localparam int FIRST = bank == 0 ? 0 : bank == 1 ? 128 : 256;
    localparam int WIDTH = bank == 2 ? 256 : 128;
    MacroClockGate #(.ENABLE_GATING(USE_CLOCK_GATING)) u_clock_gate (
      .clock(clock),
      .enable(act_capture_en[bank]),
      .gated_clock(act_clock[bank])
    );
    // Inactive banks retain their old contents, including in the ICG-bypass
    // reference. Every newly needed bank updates on the same acceptance edge.
    always_ff @(posedge act_clock[bank] or negedge reset_n)
      if (!reset_n) activation_in[FIRST +: WIDTH] <= '0;
      else if (act_capture_en[bank]) activation_in[FIRST +: WIDTH] <= cim_idata[FIRST +: WIDTH];
  end

  logic [7:0] held_address;
  logic hold_valid;
  logic [3:0] held_oc_mask;
  wire [1023:0] sram_read_data;
  wire same_held_row = hold_valid && (held_address == cim_raddr);
  wire [3:0] missing_ocs = cim_oc_mask & ~held_oc_mask;
  assign sram_read_enable = issue && (cim_station || (same_held_row && (|missing_ocs)));
  wire [3:0] sram_read_oc_mask = sram_ren ? sram_roc_mask : cim_station ? cim_oc_mask : missing_ocs;
  // Both refresh and reuse consume the SRAM's retained read output.
  // There is no second 1024-bit weight data register after the SRAM.
  // Keep weight precompute inputs stable across bubbles. Each OC qualifies
  // the shared ACT selections before lookup; correction joins after the CSA.
  MacroWeightSRAM u_weight_sram (
    .clock(memory_clock), .reset_n(reset_n),
    .timing_config(timing_config), .waen(waen), .raen(raen),
    .mbist_start(mbist_start), .repair_config(repair_config),
    .mbist_done(mbist_done), .mbist_busy(mbist_busy),
    .mbist_valid(mbist_valid), .mbist_unrepairable(mbist_unrepairable),
    .mbist_errors(mbist_errors),
    .write_enable(write_active),
    .write_address(sram_waddr),
    .write_data(sram_wdata),
    .write_mask(sram_wmask),
    .read_enable(sram_read_enable || sram_ren),
    .read_address(sram_ren ? sram_raddr : cim_raddr),
    .read_oc_mask(sram_read_oc_mask),
    .read_data(sram_read_data)
  );
  // Align local read qualification with the sampled request, not the next
  // request's live sram_ren. Payload remains in the synchronous SRAM output.
  logic sram_response_valid;
  always_ff @(posedge clock or negedge reset_n)
    if (!reset_n) sram_response_valid <= 0;
    else sram_response_valid <= sram_ren;
  assign sram_rdata = sram_response_valid ? sram_read_data : 1024'b0;

  // Only the selected OC slices of the SRAM output update on a read.
  // Track slices for the current row so a same-row OC change can fetch any
  // missing slice at the issue edge. A write invalidates the retained row.
  always_ff @(posedge memory_clock or negedge reset_n) begin
    if (!reset_n) begin
      held_address <= '0;
      hold_valid <= 1'b0;
      held_oc_mask <= '0;
    end else if (write_active || mbist_start) begin
      hold_valid <= 1'b0;
      held_oc_mask <= '0;
    end else if (sram_ren || sram_read_enable) begin
      held_address <= sram_ren ? sram_raddr : cim_raddr;
      hold_valid <= 1'b1;
      held_oc_mask <= (!sram_ren && same_held_row ? held_oc_mask : 4'b0) | sram_read_oc_mask;
    end
  end

  wire [17:0] correction_cpa;
  wire signed [17:0] phase_sum [0:3];
  // Only the four shared mode bits cross n+1. Decode correction in the CPA
  // cycle instead of storing an 18-bit correction payload for that cycle.
  logic [1:0] weight_mode_cpa;
  logic signed_en_cpa, activation_signed_cpa;
  wire cpa_mode_capture_en = |consume_in;
  // No payload reset: valid/masks cancel pending work across reset_n.
  always_ff @(posedge macro_clock) begin
    if (cpa_mode_capture_en) begin
      // W2=00, W4=01, W8=10 for the shared correction table.
      weight_mode_cpa <= {mode_w8_in, mode_w4_in};
      signed_en_cpa <= signed_en_in;
      activation_signed_cpa <= activation_signed_in;
    end
  end
  MacroW8MainCorrection u_sign_control (
    .weight_mode(weight_mode_cpa), .signed_en(signed_en_cpa),
    .activation_signed(activation_signed_cpa),
    .correction(correction_cpa)
  );
  wire [3:0] lane_end = {1'b1, mode_w2_in, ~mode_w8_in, mode_w2_in};
  // One ACT address decoder per physical pair, shared by all four OCs.
  // Each slice/plane slot is {11, 10, 01, 00} in LUT candidate order.
  wire [63:0] act_select [0:15];
  for (genvar k = 0; k < 16; k++) begin : g_act_pair
    localparam int X = 2*k, Y = 2*k+1;
    for (genvar t = 0; t < 4; t++) begin : g_slice
      wire [3:0] act_x = ({4{mode_w2_in}} & activation_in[4*(4*X+t)+:4]) |
                         ({4{mode_w4_in}} & activation_in[4*(2*X+t/2)+:4]) |
                         ({4{mode_w8_in}} & activation_in[4*X+:4]);
      wire [3:0] act_y = ({4{mode_w2_in}} & activation_in[4*(4*Y+t)+:4]) |
                         ({4{mode_w4_in}} & activation_in[4*(2*Y+t/2)+:4]) |
                         ({4{mode_w8_in}} & activation_in[4*Y+:4]);
      for (genvar j = 0; j < 4; j++) begin : g_plane
        wire x = act_x[j], y = act_y[j];
        assign act_select[k][16*t+4*j+:4] = {x & y, ~x & y, x & ~y, ~x & ~y};
      end
    end
  end
  generate
    for (genvar c = 0; c < 4; c++) begin : g_oc
      wire csa_clock;
      wire csa_capture_en = consume_in[c];
      MacroClockGate #(.ENABLE_GATING(USE_CLOCK_GATING)) u_csa_clock_gate (
        .clock(clock), .enable(csa_capture_en), .gated_clock(csa_clock)
      );
      wire result_clock;
      wire result_enable;
      assign result_enable = consume_csa[c];
      if (USE_CLOCK_GATING) begin : g_result_icg
        MacroClockGate u_clock_gate (
          .clock(clock),
          .enable(result_enable),
          .gated_clock(result_clock)
        );
      end else begin : g_result_no_icg
        assign result_clock = clock;
      end
      // Masked OC payload holds. Valid/mask identify which values belong to
      // this request; shared ACT and SRAM retained output serve active OCs.
      // Parent-blocked OCs hold at both CSA and output boundaries. Tags/valid
      // still advance for every accepted request, including result_mask=0.
      always_ff @(posedge result_clock or negedge reset_n)
        if (!reset_n) cim_odata[18*c+:18] <= '0;
        else if (result_enable) cim_odata[18*c+:18] <= phase_sum[c];
      // Shared CPA-stage correction follows the registered result masks,
      // not the next request's input-stage controls. Closed consumers see zero.
      wire [17:0] oc_correction = correction_cpa & {18{result_enable}};
      MacroW8MainOC u_compute (
        .csa_clock(csa_clock), .csa_capture_en(csa_capture_en),
        .weights(sram_read_data[256*c +: 256]), .act_select(act_select), .lane_end(lane_end),
        .mode_w2(mode_w2_in), .mode_w4(mode_w4_in), .mode_w8(mode_w8_in),
        .weight_signed(signed_en_in),
        .activation_signed(activation_signed_in),
        .correction(oc_correction), .result(phase_sum[c])
      );
    end
  endgenerate

  // Three boundaries: input n, CSA n+1, output n+2. All tags follow the data.
  always_ff @(posedge macro_clock or negedge reset_n) begin
    if (!reset_n) begin
      in_valid <= 1'b0;
      csa_valid <= 1'b0;
      mask_csa <= '0;
      consume_csa <= '0;
      phase_csa <= '0;
      activation_signed_in <= 1'b0;
      mask_in <= '0;
      consume_in <= '0;
      phase_in <= '0;
      cim_odata_valid <= 1'b0;
      cim_odata_oc_mask <= '0;
      cim_odata_phase <= '0;
    end else begin
      in_valid <= issue;
      // A bubble clears the prequalified consumer bits on the draining clock.
      consume_in <= result_request;
      csa_valid <= in_valid;
      consume_csa <= consume_in;
      cim_odata_valid <= csa_valid;
      if (issue) begin
        activation_signed_in <= digit_is_signed(cim_precision, cim_phase, cim_signed_en);
        mask_in <= cim_oc_mask;
        phase_in <= cim_phase;
      end
      if (in_valid) begin
        mask_csa <= mask_in;
        phase_csa <= phase_in;
      end
      if (csa_valid) begin
        cim_odata_oc_mask <= mask_csa;
        cim_odata_phase   <= phase_csa;
      end
    end
  end

`ifndef SYNTHESIS
`ifdef SINGLE_MACRO_ASSERTIONS
  // Verification state only; SRAM initialization survives logic reset_n.
  logic [3:0] initialized_ocs[0:255];
  initial for (int a = 0; a < 256; a++) initialized_ocs[a] = '0;
  always @(posedge clock) begin
    if (reset_n) begin
      if (mbist_start)
        initialized_ocs <= '{default:'0};
      if (sram_ren && (cim_ren || in_valid || sram_wen)) $fatal(1, "SM_PROTOCOL: regular read overlaps compute/write");
      if (sram_wen) begin
        if (cim_ren) $fatal(1, "SM_PROTOCOL: simultaneous read/write");
        // Only the pre-CSA stage still consumes SRAM output. A write at n+2
        // is legal while the previous request completes through its CPA.
        if (in_valid) $fatal(1, "SM_PROTOCOL: write before pipeline drain");
        // Reduction catches X/Z without simulator-specific handling of
        // $isunknown on a wide, temporary concatenation.
        if ((^{sram_waddr, sram_wdata, sram_wmask}) === 1'bx) $fatal(1, "SM_PROTOCOL: unknown write input");
        initialized_ocs[sram_waddr] <= initialized_ocs[sram_waddr] | ~sram_wmask;
      end
      if (issue) begin
        if ((^{cim_precision, cim_phase, cim_signed_en, cim_raddr, cim_station, cim_oc_mask,
               cim_result_mask, cim_idata}) === 1'bx)
          $fatal(1, "SM_PROTOCOL: unknown compute input");
        if (!legal_phase(cim_precision, cim_phase)) $fatal(1, "SM_PROTOCOL: illegal precision/phase");
        if (!cim_station) begin
          if (!hold_valid) $fatal(1, "SM_PROTOCOL: reuse invalid hold");
          if (cim_raddr != held_address) $fatal(1, "SM_PROTOCOL: reuse address mismatch");
        end
        // A masked write initializes only the selected OCs.
        if ((initialized_ocs[cim_raddr] & cim_oc_mask) != cim_oc_mask)
          $fatal(1, "SM_PROTOCOL: read uninitialized row");
      end
    end
  end
`endif
`endif
endmodule
`default_nettype wire
