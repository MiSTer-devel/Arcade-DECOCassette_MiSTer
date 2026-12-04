//  Based on MAME decocass_v.cpp (Juergen Buchmueller, David Haywood, GPL-2.0+)

`timescale 1 ps / 1 ps

// Centre band (road centre line): up to 4 lines from center_v_shift down, dashed 16 on / 16 off along the line.
//   rows   : vcnt = center_v_shift + 0..3, keeping the rows where (vcnt & ccb[1:0]) == (center_v_shift & ccb[1:0])
//   dashes : drawn where ((hcnt - sx) & 16) != 0, sx = center_h_shift_space[7:4] * 4; center_h_shift_space[0] = solid
//   colour : {ccb[4], ccb[5], ccb[6]}, low two bits swapped when ccb[7]; pens 0-7
// Drawn every frame; mode_set[4] (center_l_on) is not used as a gate (#unverified on the schematic).
// Same pipeline as video_bg: hcnt/vcnt at ce_pix N -> center_hit / center_pen valid after ce_pix N+4.
module video_center (
    input  wire        clk_sys,
    input  wire        ce_pix,

    input  wire [8:0]  hcnt,
    input  wire [8:0]  vcnt,

    input  wire [7:0]  color_center_bot,
    input  wire [7:0]  center_h_shift_space,
    input  wire [7:0]  center_v_shift,

    output reg         center_hit,
    output reg  [2:0]  center_pen
);

    wire [9:0] dv      = {1'b0, vcnt} - {2'b0, center_v_shift};
    wire       in_rows = (dv[9:2] == 8'd0) &&
                         ((vcnt[1:0] & color_center_bot[1:0]) == (center_v_shift[1:0] & color_center_bot[1:0]));
    wire [7:0] sx      = {2'b00, center_h_shift_space[7:4], 2'b00};
    wire [7:0] xr      = hcnt[7:0] - sx;
    wire       dash    = xr[4] | center_h_shift_space[0];
    wire       hit     = in_rows & dash & ~hcnt[8];

    wire [2:0] col     = {color_center_bot[4], color_center_bot[5], color_center_bot[6]};
    wire [2:0] pen     = color_center_bot[7] ? {col[2], col[0], col[1]} : col;

    reg        hitA, hitB, hitC;
    reg  [2:0] penA, penB, penC;
    always @(posedge clk_sys) begin
        if (ce_pix) begin
            hitA <= hit;  penA <= pen;
            hitB <= hitA; penB <= penA;
            hitC <= hitB; penC <= penB;
            center_hit <= hitC;
            center_pen <= penC;
        end
    end

endmodule
