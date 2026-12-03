`timescale 1ns/1ps
`default_nettype none
// One 32-bit weight group and ONE ACT plane: two physical pair-LUT outputs.
// W2: eight unsigned3 -> two unsigned6 rows.
// W4: four unsigned5 -> two unsigned7 rows.
// W2 and W4 share the final 5-bit 4:2. W8 directly bypasses compression.
module MacroW8MainEntry (
    input wire [15:0] body,
    input wire [7:0] extension,
    input wire is_w2, is_w4, is_w8,
    output wire [8:0] row0, row1
);
    wire [8*3-1:0] w2_operands;
    wire [4*4-1:0] w2_middle_rows;
    wire [4*5-1:0] shared_operands;
    wire [6:0] shared_sum,shared_carry;

    for (genvar n=0;n<8;n=n+1) begin : g_w2_operand
        assign w2_operands[3*n+:3]={3{is_w2}} & {extension[n],body[2*n+:2]};
    end
    // The isolated W2 compressor already produces zero in W4 and W8.
    for (genvar n=0;n<4;n=n+1) begin : g_shared_operand
        wire [4:0] w4_operand={extension[2*n+1],body[4*n+:4]};
        assign shared_operands[5*n+:5]={1'b0,w2_middle_rows[4*n+:4]} |
                                      ({5{is_w4}} & w4_operand);
    end
    // Both inputs to the shared compressor are zero in W8.
    assign row0={2'b00,shared_sum} | ({9{is_w8}} & {extension[3],body[7:0]});
    assign row1={2'b00,shared_carry} | ({9{is_w8}} & {extension[7],body[15:8]});

    // Module instances are elaborated statically, outside procedural case.
    for (genvar g=0;g<2;g=g+1) begin : g_w2_first
        MacroCompress4to2 #(.INPUT_WIDTH(3),.OUTPUT_WIDTH(4)) u_42 (
            .operands(w2_operands[12*g+:12]),
            .sum_row(w2_middle_rows[8*g+:4]),
            .carry_row(w2_middle_rows[8*g+4+:4]));
    end
    MacroCompress4to2 #(.INPUT_WIDTH(5),.OUTPUT_WIDTH(7)) u_shared_42 (
        .operands(shared_operands),.sum_row(shared_sum),.carry_row(shared_carry));
endmodule
`default_nettype wire
