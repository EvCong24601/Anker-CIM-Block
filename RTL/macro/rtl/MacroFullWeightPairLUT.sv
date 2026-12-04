`timescale 1ns/1ps
`default_nettype none
// Two physical bytes: four W2 pairs, two W4 pairs, or one W8 pair.
// All table logic depends ONLY on held weights, mode, and weight sign.
module MacroFullWeightPairTable (
    input wire [7:0] weight0, weight1,
    input wire join2, join4,
    input wire [3:0] lane_end,
    input wire weight_signed,
    output wire [7:0] sum_body,
    output wire [3:0] ext00, ext01, ext10, ext11
);
    wire [7:0] p=weight0 ^ weight1;
    wire [7:0] g=weight0 & weight1;
    wire [3:0] group_p, group_g;
    wire [7:0] carry_in;
    for (genvar t=0; t<4; t=t+1) begin : g_group
        assign group_p[t]=p[2*t+1] & p[2*t];
        assign group_g[t]=g[2*t+1] | (p[2*t+1] & g[2*t]);
    end
    // Group lookahead, with lane boundaries cut before the next group.
    assign carry_in[0]=1'b0;
    assign carry_in[2]=join2 & group_g[0];
    assign carry_in[4]=join4 & (group_g[1] |
        (group_p[1] & join2 & group_g[0]));
    assign carry_in[6]=join2 & (group_g[2] |
        (group_p[2] & join4 & group_g[1]) |
        (group_p[2] & join4 & group_p[1] & join2 & group_g[0]));
    for (genvar t=0; t<4; t=t+1) begin : g_bit
        assign carry_in[2*t+1]=g[2*t] | (p[2*t] & carry_in[2*t]);
        // Isolate only the extension-table inputs. Shared carry_in and the
        // body sum remain active across the whole logical weight lane.
        wire wx_e=weight0[2*t+1] & lane_end[t];
        wire wy_e=weight1[2*t+1] & lane_end[t];
        wire sw_e=weight_signed & lane_end[t];
        wire ci_e=carry_in[2*t+1] & lane_end[t];
        wire sx_e=wx_e ^ sw_e;
        wire sy_e=wy_e ^ sw_e;
        // F = x*W0+y*W1+2**B*sw. Include the 00 candidate in isolation.
        assign ext00[t]=sw_e;
        assign ext01[t]=sw_e & ~wx_e;
        assign ext10[t]=sw_e & ~wy_e;
        assign ext11[t]=(sx_e & sy_e) | ((sx_e | sy_e) & ci_e);
    end
    assign sum_body=p ^ carry_in;
endmodule

module MacroFullWeightPairLUT (
    input wire [7:0] weight0, weight1,
    // Each slice/plane receives four shared one-hot ACT candidates.
    input wire [63:0] act_select,
    input wire [3:0] lane_end,
    input wire join2, join4,
    input wire weight_signed, activation_signed, enable,
    // plane j: body[8*j+:8]; extension[4*j+t] belongs to slice t's MSB.
    output wire [31:0] body_planes,
    output wire [15:0] extension_planes
);
    wire [7:0] sum_body;
    wire [3:0] ext00,ext01,ext10,ext11;
    MacroFullWeightPairTable u_precompute (
        .weight0(weight0 & {8{enable}}), .weight1(weight1 & {8{enable}}),
        .join2(join2), .join4(join4), .lane_end(lane_end),
        .weight_signed(weight_signed & enable), .sum_body(sum_body),
        .ext00(ext00), .ext01(ext01), .ext10(ext10), .ext11(ext11)
    );
    for (genvar t=0; t<4; t=t+1) begin : g_slice
        wire extension_enable = enable & lane_end[t];
        for (genvar j=0; j<4; j=j+1) begin : g_plane
            wire [3:0] selection = act_select[16*t+4*j+:4];
            wire [2:0] body_select = selection[3:1] & {3{enable}};
            wire [3:0] extension_select = selection & {4{extension_enable}};
            wire [1:0] q=({2{body_select[0]}} & weight0[2*t+:2]) |
                         ({2{body_select[1]}} & weight1[2*t+:2]) |
                         ({2{body_select[2]}} & sum_body[2*t+:2]);
            wire e=(extension_select[0] & ext00[t]) | (extension_select[1] & ext01[t]) |
                   (extension_select[2] & ext10[t]) | (extension_select[3] & ext11[t]);
            // Mask sign inversion too, so an isolated LUT emits zero.
            wire invert=(j==3) && activation_signed && enable;
            wire ext_invert=(j==3) && activation_signed && extension_enable;
            assign body_planes[8*j+2*t+:2]=q ^ {2{invert}};
            assign extension_planes[4*j+t]=e ^ ext_invert;
        end
    end
endmodule
`default_nettype wire
