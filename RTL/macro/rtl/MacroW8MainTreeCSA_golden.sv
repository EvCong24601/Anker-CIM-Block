`timescale 1ns/1ps
`default_nettype none
// Arithmetic simulation model selected by MACRO_W8_CSA_GOLDEN in MacroW8MainTree.
// This model has no PDK dependency and does not model the fixed CSA topology,
// internal carry-save representation, propagation delay, or switching activity.
`ifndef SYNTHESIS
module MacroW8MainTreeCSA_golden (
    input wire [575:0] query_rows,
    output wire [15:0] sum_row, carry_row,
    output wire carry_in
);
    // Up to 16 * 511 * (1 + 2 + 4 + 8) = 122640, which needs 17 bits.
    logic [16:0] total;
    always_comb begin
        total = '0;
        // Four ACT bit-planes, each containing sixteen unsigned 9-bit rows.
        // Weight each unsigned query row by its ACT bit position.
        for (int plane = 0; plane < 4; plane++)
            for (int row = 0; row < 16; row++)
                total = total + ({8'b0, query_rows[9*(16*plane+row)+:9]} << plane);
    end
    // Split the total into two equal 16-bit rows and the remaining low bit.
    assign sum_row = total[16:1];
    assign carry_row = total[16:1];
    assign carry_in = total[0];
endmodule
`endif
`default_nettype wire
