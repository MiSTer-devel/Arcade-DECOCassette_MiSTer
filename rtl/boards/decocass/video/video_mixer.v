//  Based on MAME decocass_v.cpp (Juergen Buchmueller, David Haywood, GPL-2.0+)

module deco_video_mixer (
    input  wire        clk_sys,
    input  wire        ce_pix,

    input  wire [4:0]  fg_pen,   input  wire fg_opaque,
    input  wire [5:0]  bg_pen,   input  wire bg_opaque,
    input  wire        bg_col_a8,           // BG column address A8, aligned with bg_pen
    input  wire [4:0]  spr_pen,  input  wire spr_opaque,
    input  wire [4:0]  mis_pen,  input  wire mis_opaque,
    input  wire        center_hit,          // centre band (video_center), aligned with bg_pen
    input  wire [2:0]  center_pen,
    input  wire        obj_hit,             // 1bpp object shape (video_object), aligned with bg_pen

    input  wire [7:0]  mode_set,            // E402: bits [3], [5], [6], [7] used
    input  wire [7:0]  color_center_bot,

    output reg  [5:0]  out_pen
);

    wire bkg_ena       = mode_set[3];
    wire cross_on      = mode_set[5];
    wire tunnel_active = mode_set[6];
    wire part_h_enable = mode_set[7];

    localparam [5:0] BG_FILL = 6'd8;

    // BG pixel that also covers the centre band: pixel bits [1:0] non-zero
    wire bg_over_center = bg_opaque & (bg_pen[1:0] != 2'b00);

    // a sprite or missile pixel is on top here (the object colour only fills where neither is)
    wire spr_on = spr_opaque & (spr_pen != 5'b00000);
    wire mis_on = mis_opaque & (mis_pen != 5'b00000);

    // 1bpp object: inside the shape the palette stays on bank 0 (headlight beam, pitch markings); with
    // cross_on the shape is also drawn in its own colour where no sprite / missile is (#unverified).
    wire obj_on    = part_h_enable & obj_hit;
    wire [5:0] obj_pen = {color_center_bot[7], 1'b0, 1'b1, color_center_bot[4], color_center_bot[5], color_center_bot[6]};

    // Palette bank select (hardware: BIO-8 /PRI2 -> DSP-8 4C LS157 -> ME/ of 5B/5A vs 4B/4A).
    // The bank follows the BG column address A8 (scroll adder carry gated by mode_set[1:0]); it applies to
    // the whole pixel, every layer.
    // #unverified (4A gate inputs not traceable on the scan): suppressed when mode_set[6] & ~mode_set[5].
    // Bank 0 inside the object shape.
    wire pal_bank1 = bg_col_a8 & ~(tunnel_active & ~cross_on) & ~obj_on;

    reg [5:0] pen_next;

    always @(*) begin
        pen_next = BG_FILL;

        if (bkg_ena && bg_opaque)
            pen_next = bg_pen;

        // centre band over the BG; without cross_on the BG pixels with bits [1:0] set stay on top of it
        if (center_hit)
            pen_next = {3'b000, center_pen};
        if (!cross_on && bkg_ena && bg_over_center)
            pen_next = bg_pen;

        if (fg_opaque && (fg_pen != 5'b00000))
            pen_next = {1'b0, fg_pen};

        if (spr_on)
            pen_next = {1'b0, spr_pen};

        if (mis_on)
            pen_next = {1'b0, mis_pen};

        if (obj_on && cross_on && !spr_on && !mis_on)
            pen_next = obj_pen;

        if (pal_bank1)
            pen_next[4] = 1'b1;
    end

    always @(posedge clk_sys) begin
        if (ce_pix)
            out_pen <= pen_next;
    end

endmodule
