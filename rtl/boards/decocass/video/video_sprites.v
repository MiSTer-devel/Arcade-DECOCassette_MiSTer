//  Based on MAME decocass_v.cpp, decocass.cpp (Juergen Buchmueller, David Haywood, GPL-2.0+)

`timescale 1 ps / 1 ps

module video_sprites (
    input  wire        clk_sys,
    input  wire        ce_pix,

    input  wire [8:0]  hcnt,
    input  wire [8:0]  vcnt,

    input  wire [7:0]  color_center_bot,

    output wire [9:0]  desc_ra,
    input  wire [7:0]  desc_q,
    output wire [12:0] gfx_ra,
    input  wire [7:0]  gfx_q0,
    input  wire [7:0]  gfx_q1,
    input  wire [7:0]  gfx_q2,

    output reg  [4:0]  spr_pen,
    output reg         spr_priority
);

    localparam [7:0] SPR_X_ADJ = 8'd0;
    localparam [7:0] SPR_Y_ADJ = 8'd0;

    reg  [9:0] dsc_addr;
    wire [7:0] dsc_q = desc_q;
    assign desc_ra = dsc_addr;

    reg        s_en  [0:7];
    reg        s_fx  [0:7];
    reg        s_fy  [0:7];
    reg  [7:0] s_code[0:7];
    reg  [7:0] s_sx  [0:7];
    reg  [7:0] s_sy  [0:7];

    reg  [4:0] scan, scan_d;
    wire [2:0] scan_spr  = scan[4:2];
    wire [1:0] scan_byte = scan[1:0];
    wire [9:0] scan_addr = 10'h380 - {scan_spr, 7'b0} + {scan_byte, 5'b0};

    always @(posedge clk_sys) begin
        if (ce_pix) begin
            case (scan_d[1:0])
                2'd0: begin
                    s_en[scan_d[4:2]] <= dsc_q[0];
                    s_fy[scan_d[4:2]] <= dsc_q[1];
                    s_fx[scan_d[4:2]] <= dsc_q[2];
                end
                2'd1: s_code[scan_d[4:2]] <= dsc_q;
                2'd2: s_sy[scan_d[4:2]]   <= 8'd240 - dsc_q + SPR_Y_ADJ;
                2'd3: s_sx[scan_d[4:2]]   <= 8'd240 - dsc_q + SPR_X_ADJ;
            endcase
            dsc_addr <= scan_addr;
            scan_d   <= scan;
            scan     <= scan + 1'b1;
        end
    end

    // REVERT-2026-12-01: original single-winner pixel stage commented out below. It picked the
    // highest-numbered sprite whose 16x16 box covered the pixel, so that sprite's TRANSPARENT pixels
    // hid any sprite underneath (Pro Soccer: player bodies cut off by an overlapping sprite box).
//     integer k;
//     reg        win_valid;
//     reg  [7:0] win_code;
//     reg        win_fx, win_fy;
//     reg  [3:0] win_col;
//     reg  [3:0] win_row;
//     reg  [7:0] dx, dy;
//     always @(*) begin
//         win_valid = 1'b0; win_code = 8'd0; win_fx = 1'b0; win_fy = 1'b0;
//         win_col = 4'd0; win_row = 4'd0;
//         for (k = 0; k < 8; k = k + 1) begin
//             dx = hcnt[7:0] - s_sx[k];
//             dy = vcnt[7:0] - s_sy[k];
//             if (s_en[k] && (dx < 8'd16) && (dy < 8'd16)) begin
//                 win_valid = 1'b1;
//                 win_code  = s_code[k];
//                 win_fx    = s_fx[k];
//                 win_fy    = s_fy[k];
//                 win_col   = dx[3:0];
//                 win_row   = dy[3:0];
//             end
//         end
//     end
//
//     wire [3:0] gcol = win_fx ? (4'd15 - win_col) : win_col;
//     wire [3:0] grow = win_fy ? (4'd15 - win_row) : win_row;
//
//     wire [12:0] gfx_addr = {win_code, ~gcol[3], grow};
//
//     wire [7:0] gp0 = gfx_q0, gp1 = gfx_q1, gp2 = gfx_q2;
//     reg [12:0] gfx_ra_h;
//     always @(posedge clk_sys) if (ce_pix) gfx_ra_h <= gfx_addr;
//     assign gfx_ra = gfx_ra_h;
//
//     reg  [2:0] bit_r;
//     reg        valid_r;
//     always @(posedge clk_sys) begin
//         if (ce_pix) begin
//             bit_r   <= 3'd7 - gcol[2:0];
//             valid_r <= win_valid;
//         end
//     end
//
//     wire [2:0] pen3 = { gp2[bit_r], gp1[bit_r], gp0[bit_r] };
//
//     always @(posedge clk_sys) begin
//         if (ce_pix) begin
//             if (valid_r && (pen3 != 3'b000)) begin
//                 spr_pen      <= {1'b0, color_center_bot[1], pen3};
//                 spr_priority <= 1'b1;
//             end else begin
//                 spr_pen      <= 5'b00000;
//                 spr_priority <= 1'b0;
//             end
//         end
//     end

    // Per-pixel sprite composite. clk_sys = 16 x ce_pix, so in the 16 cycles after each ce_pix all
    // 8 sprites' gfx bytes are read in turn (pool RAM, 1-cycle latency) and the highest-numbered
    // OPAQUE sprite pixel wins (MAME draw order 0..7, later on top; transparent never covers).
    // Output latency unchanged: hcnt/vcnt at ce_pix N -> spr_pen valid after ce_pix N+1.
    integer k;
    reg  [7:0] dx [0:7];
    reg  [7:0] dy [0:7];
    reg  [7:0] hit_c;
    reg [12:0] addr_c [0:7];
    reg  [2:0] bit_c  [0:7];
    always @(*) begin
        for (k = 0; k < 8; k = k + 1) begin
            dx[k]     = hcnt[7:0] - s_sx[k];
            dy[k]     = vcnt[7:0] - s_sy[k];
            hit_c[k]  = s_en[k] && (dx[k] < 8'd16) && (dy[k] < 8'd16);
            // gcol/grow with flips; gfx byte = {code, ~gcol[3], grow}, bit = 7 - gcol[2:0]
            addr_c[k] = {s_code[k],
                         ~(s_fx[k] ? ~dx[k][3] : dx[k][3]),
                         (s_fy[k] ? (4'd15 - dy[k][3:0]) : dy[k][3:0])};
            bit_c[k]  = 3'd7 - (s_fx[k] ? (3'd7 - dx[k][2:0]) : dx[k][2:0]);
        end
    end

    reg  [7:0] hit_l;
    reg [12:0] addr_l [0:7];
    reg  [2:0] bit_l  [0:7];
    reg  [3:0] seq;
    reg [12:0] gfx_ra_h;
    reg  [2:0] idx_d1, idx_d2;
    reg        v_d1, v_d2;
    reg  [2:0] acc_pen;
    reg        acc_v;
    wire [2:0] smp_bit = bit_l[idx_d2];
    wire [2:0] smp_pen = { gfx_q2[smp_bit], gfx_q1[smp_bit], gfx_q0[smp_bit] };
    assign gfx_ra = gfx_ra_h;

    always @(posedge clk_sys) begin
        // issue: one sprite per clk after the latch
        gfx_ra_h <= addr_l[seq[2:0]];
        idx_d1   <= seq[2:0];
        v_d1     <= ~seq[3] & hit_l[seq[2:0]];
        idx_d2   <= idx_d1;
        v_d2     <= v_d1;

        if (ce_pix) begin
            for (k = 0; k < 8; k = k + 1) begin
                addr_l[k] <= addr_c[k];
                bit_l[k]  <= bit_c[k];
            end
            hit_l <= hit_c;
            seq   <= 4'd0;
            v_d1  <= 1'b0;
            v_d2  <= 1'b0;
            if (acc_v) begin
                spr_pen      <= {1'b0, color_center_bot[1], acc_pen};
                spr_priority <= 1'b1;
            end else begin
                spr_pen      <= 5'b00000;
                spr_priority <= 1'b0;
            end
            acc_v   <= 1'b0;
            acc_pen <= 3'b000;
        end else begin
            if (~seq[3]) seq <= seq + 4'd1;
            // sample: data on q belongs to idx_d2; ascending order -> higher index overwrites
            if (v_d2 && (smp_pen != 3'b000)) begin
                acc_pen <= smp_pen;
                acc_v   <= 1'b1;
            end
        end
    end

endmodule
