`timescale 1ns/1ps
`default_nettype none
module MacroW8MainCorrection (
    input wire [2:0] weight_select,  // {W8, W4, W2}
    input wire signed_en, activation_signed,
    output wire [17:0] correction
);
    // Npairs=128/B; Cpair=15*2**B*sw+8*(2**(B+1)-1)*sa-16*2**B*sw*sa.
    // Output is -Npairs*Cpair modulo 2**18, shared by the four OCs.
    // Include sw=0,sa=1 for an independently complete arithmetic contract.
    logic [17:0] correction_w2, correction_w4, correction_w8;
    always_comb begin
        case ({signed_en,activation_signed})
            2'b01: {correction_w8,correction_w4,correction_w2} =
                   {18'h30080,18'h3E100,18'h3F200};
            2'b10: {correction_w8,correction_w4,correction_w2} =
                   {18'h31000,18'h3E200,18'h3F100};
            2'b11: {correction_w8,correction_w4,correction_w2} =
                   {18'h31080,18'h3E300,18'h3F300};
            default: {correction_w8,correction_w4,correction_w2} = '0;
        endcase
    end
    assign correction = ({18{weight_select[0]}} & correction_w2) |
                        ({18{weight_select[1]}} & correction_w4) |
                        ({18{weight_select[2]}} & correction_w8);
endmodule
`default_nettype wire
