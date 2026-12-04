`timescale 1ns/1ps
`default_nettype none
// Extracted mapped CSA followed by a synthesizable final carry-propagate sum.
// CSA outputs are captured together; correction is decoded from shared
// n+1 mode registers and added during the CPA cycle, without payload DFFs.
module MacroW8MainTree (
    input wire csa_clock,
    input wire csa_capture_en,
    input wire [575:0] query_rows,
    input wire [17:0] correction,
    output wire signed [17:0] result
);
    wire [15:0] sum_row,carry_row;
    wire carry_in;
    logic [15:0] sum_row_q,carry_row_q;
    logic carry_in_q;
`ifdef SYNTHESIS
    MacroW8MainTreeCSA u_csa (
`elsif MACRO_W8_CSA_GOLDEN
    MacroW8MainTreeCSA_golden u_csa (
`else
    MacroW8MainTreeCSA u_csa (
`endif
        .query_rows(query_rows),
        .sum_row(sum_row),
        .carry_row(carry_row),
        .carry_in(carry_in)
    );
    // Payload needs no reset: top-level valid state cancels pending requests.
    always_ff @(posedge csa_clock) begin
        if (csa_capture_en) begin
            sum_row_q <= sum_row;
            carry_row_q <= carry_row;
            carry_in_q <= carry_in;
        end
    end
    // Zero-extend the two unsigned CSA rows for the 18-bit CPA.
    // Add the shared correction exactly once here.
    // Retain the low 18 bits and interpret their bit pattern as signed.
    assign result = {2'b00, sum_row_q} + {2'b00, carry_row_q}
                  + correction + {17'b0, carry_in_q};
endmodule
`default_nettype wire
