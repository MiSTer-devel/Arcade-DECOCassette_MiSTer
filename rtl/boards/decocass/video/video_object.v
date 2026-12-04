//  Based on MAME decocass_v.cpp, decocass.cpp (Juergen Buchmueller, David Haywood, GPL-2.0+)

`timescale 1 ps / 1 ps

// 1bpp object ("part" / headlight shape): two 64x64 1bpp shapes in objectram ($D800-$DBFF), placed side by side
// (shape 1 left, shape 0 right) and mirrored top/bottom, 128 x 128 pixels around (part_h_shift, part_v_shift).
// obj_hit = the shape has a set pixel here. The mixer decides what it does (palette bank 0 inside, optional colour).
// objectram byte for shape o, row r, column c: {~r[5:0], o, ~c[5:3]}, pixel = bit 7 - c[2:0].
// Same pipeline as video_bg: hcnt/vcnt at ce_pix N -> obj_hit valid after ce_pix N+4 (aligned with bg_col_a8).
module video_object (
    input  wire        clk_sys,
    input  wire        ce_pix,

    input  wire [8:0]  hcnt,
    input  wire [8:0]  vcnt,

    input  wire [7:0]  part_h_shift,
    input  wire [7:0]  part_v_shift,

    output reg  [9:0]  obj_ra,
    input  wire [7:0]  obj_q,

    output reg         obj_hit
);

    // vertical centre line of the shape: sy = 65 - part_v_shift, wrapped into 0..255
    wire [9:0] sy_raw = 10'd65 - {2'b0, part_v_shift};
    wire [9:0] sy     = sy_raw[9] ? (sy_raw + 10'd256) : sy_raw;
    wire [9:0] dy     = {1'b0, vcnt} - sy;                       // -64..63 inside
    wire       in_y   = (dy[9:6] == 4'b1111) || (dy[9:6] == 4'b0000);
    wire [5:0] row    = dy[9] ? ~dy[5:0] : dy[5:0];              // mirrored above the centre line

    // left edge: sx = part_h_shift - 128
    wire [9:0] dx     = {1'b0, hcnt} + 10'd128 - {2'b0, part_h_shift};   // 0..127 inside
    wire       in_x   = (dx[9:7] == 3'b000);
    wire       shape  = ~dx[6];                                  // 1 = left half, 0 = right half

    reg        winA;
    reg  [2:0] bitA;
    reg        hitB, hitC;
    always @(posedge clk_sys) begin
        if (ce_pix) begin
            obj_ra  <= {~row, shape, ~dx[5:3]};
            winA    <= in_x & in_y;
            bitA    <= ~dx[2:0];
            hitB    <= winA & obj_q[bitA];
            hitC    <= hitB;
            obj_hit <= hitC;
        end
    end

endmodule
