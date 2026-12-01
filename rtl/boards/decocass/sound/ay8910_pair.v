//  Based on MAME decocass.cpp (Juergen Buchmueller, David Haywood, GPL-2.0+)

module ay8910_pair (
    input  wire        clk_sys,
    input  wire        ce_hclk2,
    input  wire        ce_audio,
    input  wire        reset,

    input  wire        ay1_data_we,
    input  wire        ay1_addr_we,
    input  wire        ay2_data_we,
    input  wire        ay2_addr_we,
    input  wire [7:0]  audio_dout,

    output wire [15:0] sound_out,

    output wire        ay1_rst,
    output wire        ay1_ce,
    output wire        ay1_bdir,
    output wire        ay1_bc1,
    output wire [7:0]  ay1_din,
    input  wire [17:0] ay1_mix,
    input  wire        ay1_sample,
    output wire        ay2_rst,
    output wire        ay2_ce,
    output wire        ay2_bdir,
    output wire        ay2_bc1,
    output wire [7:0]  ay2_din,
    input  wire [17:0] ay2_mix
);

    // Bus codes to the two AY-3-8910 (ay8910sv): the CPU's write cycle to the address / data window is held on the
    // bus for the whole cycle (address latch = {bdir,bc1} 11, data write = 10); the chip carries the access out
    // at the end of the cycle with the data bus of its last clock.
    assign ay1_rst  = reset;
    assign ay1_ce   = ce_hclk2;
    assign ay1_bdir = ay1_addr_we | ay1_data_we;
    assign ay1_bc1  = ay1_addr_we;
    assign ay1_din  = audio_dout;

    assign ay2_rst  = reset;
    assign ay2_ce   = ce_hclk2;
    assign ay2_bdir = ay2_addr_we | ay2_data_we;
    assign ay2_bc1  = ay2_addr_we;
    assign ay2_din  = audio_dout;

    // Sum of both chips (mix: 32768 = full scale, legacy output has -12288 per chip with every channel off).
    // DC blocker, one step per sample; reset value = the idle level so there is no start-up thump.
    wire signed [18:0] ay_sum = $signed({ay1_mix[17], ay1_mix}) + $signed({ay2_mix[17], ay2_mix});
    reg  signed [31:0] ay_dc  = -32'sd100663296;                       // -24576 << 12
    wire signed [18:0] ay_x   = ay_sum - ay_dc[30:12];
    always @(posedge clk_sys) begin
        if (reset)            ay_dc <= -32'sd100663296;
        else if (ay1_sample)  ay_dc <= ay_dc + {{13{ay_x[18]}}, ay_x};
    end

    // Route level 0.40 per chip, trimmed x1.087 for the output low-pass (14247 / 32768); saturated to 16 bit
    wire signed [34:0] ay_scaled = (ay_x * 16'sd14247) >>> 15;
    wire signed [15:0] sound_mixed = (ay_scaled >  35'sd32767) ? 16'sd32767 :
                                     (ay_scaled < -35'sd32768) ? -16'sd32768 : ay_scaled[15:0];

    tp_lpf_light lpf (
        .clk   (clk_sys),
        .reset (reset),
        .in    (sound_mixed),
        .out   (sound_out)
    );

endmodule
