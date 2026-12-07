//============================================================================
//
//  DECO Cassette System (Data East, 1980-1985) for MiSTer
//  Copyright (C) 2026 Rodimus
//
//  Lock'n'Chase, Burger Time and the rest of the supported cassette catalogue.
//
//  Permission is hereby granted, free of charge, to any person obtaining a
//  copy of this software and associated documentation files (the "Software"),
//  to deal in the Software without restriction, including without limitation
//  the rights to use, copy, modify, merge, publish, distribute, sublicense,
//  and/or sell copies of the Software, and to permit persons to whom the
//  Software is furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in
//  all copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
//  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//  DEALINGS IN THE SOFTWARE.
//
//============================================================================

module emu
(
    `include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
// SDRAM pins are now driven by sdram_dongle (NeoGeo sdram.sv) — tie-off removed.
assign FB_FORCE_BLANK = '0;

assign VGA_F1 = '0;
assign VGA_SCALER = '0;
assign VGA_DISABLE = '0;
assign HDMI_FREEZE = '0;
assign HDMI_BLACKOUT = '0;
assign HDMI_BOB_DEINT = '0;

assign AUDIO_MIX = '0;

assign LED_DISK = '0;
assign LED_POWER = '0;
assign BUTTONS = '0;

// Screen is ROT270 (vertical monitor). Aspect ratio from status[1:0]
// (0=3:4 original, 1=native)
wire [31:0] status;
wire aspect_wide = status[1];
assign VIDEO_ARX = aspect_wide ? 12'd4 : 12'd3;
assign VIDEO_ARY = aspect_wide ? 12'd3 : 12'd4;

`include "build_id.v"
localparam CONF_STR = {
	"DECOCassette;;",
	"P1,Video Options;",
	"P1O[1],Aspect Ratio,3:4,Original;",
	"P1O[2],Orientation,Vertical,Horizontal;",
	"P1O[12],Flip Screen,Off,On;",
	"P1O[17:15],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
	"-;",
	"P2,Pause Options;",
	"P2O[25],Pause when OSD is open,On,Off;",
	"P2O[26],Dim video after 10s,On,Off;",
	"-;",
	"O[24],Autosave Hiscores,Off,On;",
	"O[29:27],Fast Load,Off,2x,4x,8x,16x,PLAID;",
	"O[21:18],SDRAM Clk Phase,Auto,0.0ns,0.7ns,1.3ns,2.0ns,2.6ns,3.3ns,3.9ns,4.6ns,5.2ns,5.9ns,6.5ns,7.2ns,7.8ns,8.5ns,9.1ns;",
	"-;",
	"DIP;",
	"-;",
	"R0,Reset;",
	"J1,Button 1,Button 2,Coin,Start 1P,Start 2P,Pause,R Right,R Left,R Down,R Up;",
	"jn,A,B,Select,Start,R,L;",
	"V,v",`BUILD_DATE
};

////////////////////   CLOCKS   ///////////////////
//
// Single 96 MHz PLL output -> clk_sys. All DECO Cassette CEs are
// derived in clock_div (task 04).
//
// IMPORTANT: rtl/pll/pll_0002.v must be regenerated in the Quartus
// PLL Megafunction wizard so outclk_0 = 96.0 MHz (8 x 12 MHz master).
// Until that's done, the build compiles but timing is wrong.

wire clk_sys;
wire pll_locked;

wire        CLK_SDRAM;          // 96 MHz, same as clk_sys at phase position 0
wire [63:0] reconfig_to_pll, reconfig_from_pll;

pll pll
(
    .refclk   (CLK_50M),
    .rst      (1'b0),
    .outclk_0 (clk_sys),
    .outclk_1 (CLK_SDRAM),
    .locked   (pll_locked),
    .reconfig_to_pll   (reconfig_to_pll),
    .reconfig_from_pll (reconfig_from_pll)
);

// SDRAM clock phase. One DPS step = VCO/8 = 163 ps
// (768 MHz VCO), 64 per 96 MHz period; manual OSD entries are 4 steps. Auto: the dongle
// SDRAM path below sweeps all 64 after a dongle load and parks mid-window.
wire        cfg_waitrequest, cfg_write;
wire  [5:0] cfg_address;
wire [31:0] cfg_data;

pll_cfg pll_cfg
(
    .mgmt_clk(CLK_50M),
    .mgmt_reset(1'b0),
    .mgmt_waitrequest(cfg_waitrequest),
    .mgmt_read(1'b0),
    .mgmt_readdata(),
    .mgmt_write(cfg_write),
    .mgmt_address(cfg_address),
    .mgmt_writedata(cfg_data),
    .reconfig_to_pll(reconfig_to_pll),
    .reconfig_from_pll(reconfig_from_pll)
);

wire  [6:0] cal_ph;
wire        cal_tgl, cal_hold, ph_ack_tgl;

sdram_phase_ctl #(.CNT_SEL(5'd1), .MAN_STEP(7'd4)) phase_ctl
(
    .clk(CLK_50M),
    .sel(status[21:18]),
    .cal_val(cal_ph),
    .cal_tgl(cal_tgl),
    .ack_tgl(ph_ack_tgl),
    .cfg_waitrequest(cfg_waitrequest),
    .cfg_write(cfg_write),
    .cfg_address(cfg_address),
    .cfg_data(cfg_data)
);

// Phase moved: ack the calibrator and drop the prefetched byte.
reg  [2:0] ph_ack_s = 3'd0;
always @(posedge clk_sys) ph_ack_s <= {ph_ack_s[1:0], ph_ack_tgl};
wire       sd_recal = ph_ack_s[2] ^ ph_ack_s[1];

// Alias for legacy port names in screen_rotate / arcade_video below:
wire clk_vid = clk_sys;


wire pause_cpu;   // driven by pause_inst far below
wire ce_hclk_raw, ce_hclk1_raw, ce_hclk2_raw, ce_hclk4_raw, ce_audio_raw, ce_tape_raw;
wire hs_pause;    // driven by the hiscore instance far below
wire [15:0] hs_address;
wire  [7:0] hs_data_in, hs_data_out;
wire        hs_write_enable;
wire pl_restart;
wire ce_pix;

clock_div clock_div_inst (
    .clk_sys  (clk_sys),
    .reset    (~pll_locked),
    .ce_hclk  (ce_hclk_raw),
    .ce_hclk1 (ce_hclk1_raw),
    .ce_hclk2 (ce_hclk2_raw),
    .ce_hclk4 (ce_hclk4_raw),
    .ce_audio (ce_audio_raw),
    .ce_tape  (ce_tape_raw),
    .ce_pix   (ce_pix)
);

///////////////////////////////////////////////////

wire  [1:0] buttons;
wire        forced_scandoubler;
wire        video_rotated;
wire        direct_video;

wire        ioctl_download;
wire        ioctl_upload;
wire        ioctl_upload_req;
wire  [7:0] ioctl_index;
wire        ioctl_wr;
wire [24:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire  [7:0] ioctl_din;
wire        ioctl_wait;   // throttles HPS ROM download while a DDR3 dongle write is in flight

wire [15:0] joystick_0, joystick_1;
wire [15:0] joystick_r_analog_0;   // right analog stick: [15:8]=Y signed, [7:0]=X signed
wire [15:0] joystick_r_analog_1;   // P2 right analog stick (cocktail)
wire [10:0] ps2_key;

wire [21:0] gamma_bus;

hps_io #(.CONF_STR(CONF_STR)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),

	.buttons(buttons),
	.status(status),
	.status_menumask({direct_video}),

	.forced_scandoubler(forced_scandoubler),
	.video_rotated(video_rotated),
	.gamma_bus(gamma_bus),
	.direct_video(direct_video),

	.ioctl_download(ioctl_download),
	.ioctl_upload(ioctl_upload),
	.ioctl_upload_req(ioctl_upload_req),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_din(ioctl_din),
	.ioctl_index(ioctl_index),
	.ioctl_wait(ioctl_wait),

	.joystick_0(joystick_0),
	.joystick_1(joystick_1),
	.joystick_r_analog_0(joystick_r_analog_0),
	.joystick_r_analog_1(joystick_r_analog_1),
	.ps2_key(ps2_key)
);

// Keyboard coin/start (default keys): 1 = 1P Start, 2 = 2P Start, 5 = Coin 1, 6 = Coin 2.
// Keyboard: controllers.sv ctl_keyboard. STD_EXT 1 = these keys need the non-extended code (ps2_key[8] = 0).
// kb[6] 1, kb[7] 2, kb[8] 5, kb[9] 6. No toggle keys, so pause changes nothing.
wire [12:0] kb;
/* verilator lint_off PINCONNECTEMPTY */
ctl_keyboard #(.STD_EXT(1)) keyboard(.clk(clk_sys), .ps2_key(ps2_key), .pause(pause_cpu), .kb(kb), .kbx());
/* verilator lint_on PINCONNECTEMPTY */
wire kb_start1 = kb[6];
wire kb_start2 = kb[7];
wire kb_coin1  = kb[8];
wire kb_coin2  = kb[9];


// =========================================================================
// Phase 03: stubbed core. Every block below gets reworked in later phases.
//
//   clocks      -> task 04
//   reset/DIP   -> task 26
//   pause       -> already wired (kept)
//   video       -> tasks 07-11
//   audio       -> tasks 12-14
//   inputs      -> task 23
//   ROM/MRA     -> task 25
// =========================================================================

// =========================================================================
// INTEGRATED CORE — WAVE 6 INTEGRATION PASS
// =========================================================================

// Reset and DIP handling
// cal_hold keeps the game in reset through the phase sweep
wire reset = (RESET | status[0] | buttons[1] | ioctl_download | cal_hold | pl_restart);   // pl_restart: PLAID toggled mid-load
// Pause uses a reset WITHOUT ioctl_download so it can engage DURING the cassette load too
// (the loader is pausable; with `| ioctl_download` in it, pause could not engage during the load).
// Safe: the SD->SDRAM write path is NOT gated by pause_cpu, so the transfer still finishes; only the CPUs/8041/
// streamer freeze. Real resets (hard / OSD status[0] / hw button) still suppress pause.
wire pause_reset = (RESET | status[0] | buttons[1]);

// DECO has BIOS-RESERVED DIP bits that MUST be set or the game
// mis-boots. The game's FIRST init instruction is `lda $e301` (DSW2) then `eor #$ff` and it
// table-branches on the result; a wrong DSW2 derails init → wrong (zero) decompress count at
// $4A7D → runaway copy tramples the stack → lockup. Factory defaults:
//   DSW1 = 0x3F : Coin 1C/1C, "Type of Tape"=MD(Small)=0x30 (SW1:5,6, "Used by the bios"), Upright
//   DSW2 = 0xFF : option bits all-default + "Country Code"=A=0xe0 (SW2:6,7,8, "DON'T CHANGE")
// Powering up at $00 made Country Code=000 (not a valid code) → the lockup.
// See vault note "DECO Cassette BIOS-reserved DIP switches".
reg [7:0] sw[8];
initial begin
	// DSW byte order: sw[2] = DSW2, sw[3] = DSW1, so Country Code (DSW2[7:5]) lands on OSD-reachable
	// bits 21-23, not bit 31. The OSD drops bit 31, which made Country Code default to E and never reach A.
	// The 3 module instances below feed .dsw2 from sw[2] and .dsw1 from sw[3];
	// both MRAs use default "00,00,FF,3F" (DSW2 bits 16-23, DSW1 bits 24-31).
	sw[0] = 8'h00; sw[1] = 8'h00; sw[2] = 8'hFF; sw[3] = 8'h3F;
	sw[4] = 8'h00; sw[5] = 8'h00; sw[6] = 8'h00; sw[7] = 8'h00;
end
wire [2:0] sw_idx = ioctl_addr[2:0];
always @(posedge clk_sys)
	if (ioctl_wr && (ioctl_index==8'd254) && !ioctl_addr[24:3])   // every DIP byte (MRA <switches>, OSD); `initial` covers sets without <switches>
		sw[sw_idx] <= ioctl_dout;


// ============================================================================
// DDR3 dongle storage (Stage 2) — full 1 MB multigame dongle ROM via Sorgelig ddram.sv (rtl/mem/ddram.sv).
// Runs on clk_sys (= DDRAM_CLK) -> no clock-domain crossing. DDR byte address = dongle offset (base 0).
//  LOAD: ioctl index 1 streamed to DDR3, HPS throttled by ioctl_wait while each write is in flight.
//  READ: prefetch the byte at dprom_addr whenever it changes; the 6502 reads far slower than DDR latency.
// ============================================================================
reg  [7:0]  dprom_q_ddr;     // latched dongle byte (read result) -> board dprom_q
wire [19:0] dprom_addr;      // 20-bit (1 MB) for the Darksoft multigame; legacy types use low bits
assign DDRAM_CLK = clk_sys;
wire ddr_loading = ioctl_download;

// The dongle load FSM, the SDRAM controller's .init and the swatch capture flags reset ONLY at FPGA config, never
// on status[0] / RESET / ioctl_download: a game reset must not wipe the SDRAM (no re-download) or stall the load path.
reg [3:0] sdram_por_cnt = 4'd0;
wire      sdram_ld_reset = ~&sdram_por_cnt;   // high ~15 clk_sys cycles after config, then low FOREVER
always @(posedge clk_sys) if (sdram_ld_reset) sdram_por_cnt <= sdram_por_cnt + 1'b1;

// Dongle ROM on its own ioctl index 1 (the MRA layout); the stream is 0-based, so the dongle offset = ioctl_addr.
wire        dongle_ld      = (ioctl_index == 8'd1);
wire [27:0] dongle_ld_addr = {3'd0, ioctl_addr};

reg  [26:1] sd_addr;
reg  [15:0] sd_din;
reg  [1:0]  sd_bs;
reg         sd_rd, sd_wr, sd_refresh, sd_busy, sd_was_rd;
reg         sd_old_ready;   // track ready edges for the accept/complete handshake
reg  [9:0]  sd_refresh_cnt;
reg  [19:0] sd_last_addr;
wire        sd_ready;
wire [15:0] sd_dout;

// Every dongle write request is latched the instant it arrives and drained once the FSM is free: a 1-clk ioctl_wr
// landing on a busy cycle (e.g. a refresh tail) would otherwise be lost (Darksoft cold-boot yellow screen).
reg         wr_req_pend;
reg  [20:0] wr_req_addr;
reg  [7:0]  wr_req_data;

// ---- SDRAM clock phase calibration ----
// Reference = the dongle region (index 1, SDRAM word 0 up), checksummed as it downloads.
// This path always reads at completion (Normal), so only Normal may win the sweep.
wire        cal_busy, cal_rd_go;
wire [14:0] cal_rd_word;
reg         sd_cal = 1'b0;
reg   [7:0] dl_prev = 8'd0;
reg  [15:0] sd_dout_d1;
always @(posedge clk_sys) sd_dout_d1 <= sd_dout;
always @(posedge clk_sys) if (ioctl_wr && dongle_ld) dl_prev <= ioctl_dout;
// Refresh fires only on the idle all-ones count: keep the bus free for its last 32 cycles.
wire        cal_take = !sd_busy && !wr_req_pend && cal_rd_go && (sd_refresh_cnt[9:5] != 5'h1F);
wire        cal_cpl  = sd_busy && sd_ready && !sd_rd && !sd_wr && sd_was_rd && sd_cal;

sdram_phase_cal #(.POS(7'd64), .LATCH_MASK(4'b0010), .QUIET_BITS(22)) phase_cal
(
    .clk(clk_sys), .por_reset(sdram_ld_reset),
    .ref_clr(ioctl_wr && dongle_ld && (ioctl_addr == 25'd0)),
    .ref_wd(ioctl_wr && dongle_ld && ioctl_addr[0]),
    .ref_w({ioctl_dout, dl_prev}),
    .ph_auto(status[21:18] == 4'd0), .ld_busy(ioctl_download | status[0]), .dl_active(ioctl_download),
    .blocked(1'b0),
    .ph_req_val(cal_ph), .ph_req_tgl(cal_tgl), .ph_ack(sd_recal),
    .rd_go(cal_rd_go), .rd_word(cal_rd_word), .rd_take(cal_take), .rd_cpl(cal_cpl),
    .sd_dout(sd_dout), .sd_dout_d1(sd_dout_d1),
    .busy(cal_busy), .hold(cal_hold)
);


// Throttle the HPS while a dongle write is requested/in-flight (combinational so it lands in time).
// cal_busy holds the HPS while an aborted sweep restores the phase
assign ioctl_wait = sd_busy || (ioctl_wr && dongle_ld) || cal_busy;

// SDRAM handshake on ready EDGES: hold rd / wr until the controller accepts (ready 1 -> 0), complete (latch read
// data / free busy) when ready returns high with the strobe cleared. Refresh = a one-edge toggle (no busy wait).
always @(posedge clk_sys) begin
	if (sdram_ld_reset) begin   // not `reset`: must run during ioctl_download
		sd_rd <= 0; sd_wr <= 0; sd_refresh <= 0; sd_busy <= 0; sd_was_rd <= 0;
		sd_last_addr <= 20'hFFFFF; sd_refresh_cnt <= 0; sd_old_ready <= 1'b1;
		wr_req_pend <= 1'b0;
		sd_cal <= 1'b0;
	end else begin
		sd_refresh_cnt <= sd_refresh_cnt + 1'b1;
		sd_old_ready   <= sd_ready;

		// latch every dongle write request unconditionally, the instant it
		// arrives — independent of sd_busy — so a strobe landing on a busy cycle is queued, not lost.
		// ioctl_wait (assign above) already includes `ioctl_wr && dongle_ld`, so HPS is already being
		// held off for this exact cycle regardless; this just makes sure the byte itself is captured.
		if (ioctl_wr && dongle_ld) begin
			wr_req_pend <= 1'b1;
			wr_req_addr <= dongle_ld_addr[20:0];
			wr_req_data <= ioctl_dout;
		end

		// Controller accepted the request (ready fell 1->0): drop the strobe so the op runs exactly once.
		if (sd_old_ready && !sd_ready) begin
			sd_rd <= 0;
			sd_wr <= 0;
		end

		if (sd_busy) begin
			// rd/wr COMPLETE = ready back HIGH with the strobe already cleared (it fell, then rose).
			if (sd_ready && !sd_rd && !sd_wr) begin
				// a calibration read must not land in dprom_q_ddr
				if (sd_was_rd && !sd_cal) dprom_q_ddr <= sd_last_addr[0] ? sd_dout[15:8] : sd_dout[7:0];
				sd_cal <= 1'b0;
				sd_busy <= 0;
			end
		end else begin
			if (wr_req_pend) begin                                 // LOAD: latched byte -> 16-bit SDRAM
				sd_addr     <= wr_req_addr[20:1];
				sd_din      <= {wr_req_data, wr_req_data};
				sd_bs       <= wr_req_addr[0] ? 2'b10 : 2'b01;     // high/low byte lane
				sd_wr       <= 1; sd_busy <= 1; sd_was_rd <= 0;
				wr_req_pend <= 1'b0;
				sd_last_addr <= 20'hFFFFF;                         // write invalidates the read cache -> re-fetch after load
			end else if (!ioctl_download && !cal_busy && dprom_addr[19:0] != sd_last_addr) begin   // READ: prefetch
				sd_last_addr <= dprom_addr[19:0];
				sd_addr  <= {7'd0, dprom_addr[19:1]};
				sd_rd    <= 1; sd_busy <= 1; sd_was_rd <= 1;
			end else if (&sd_refresh_cnt) begin                    // periodic AUTO_REFRESH: one-edge toggle
				sd_refresh <= ~sd_refresh;
			end else if (cal_take) begin
				sd_addr <= {11'd0, cal_rd_word};
				sd_rd   <= 1; sd_busy <= 1; sd_was_rd <= 1; sd_cal <= 1;
			end
		end
		// a phase move invalidates the prefetched byte
		if (sd_recal) sd_last_addr <= 20'hFFFFF;
	end
end

sdram sdram_dongle (
	.init       (sdram_ld_reset),   // init early, stay ready through ioctl_download
	.clk        (clk_sys),
	.SDRAM_DQ   (SDRAM_DQ),   .SDRAM_A    (SDRAM_A),    .SDRAM_DQML (SDRAM_DQML), .SDRAM_DQMH (SDRAM_DQMH),
	.SDRAM_BA   (SDRAM_BA),   .SDRAM_nCS  (SDRAM_nCS),  .SDRAM_nWE  (SDRAM_nWE),  .SDRAM_nRAS (SDRAM_nRAS),
	// SDRAM_CLK is driven from CLK_SDRAM below
	.SDRAM_nCAS (SDRAM_nCAS), .SDRAM_CKE  (SDRAM_CKE),  .SDRAM_CLK  (),  .SDRAM_EN   (1'b1),
	.sel        (1'b1),
	.addr       (sd_addr),    .dout (sd_dout), .din (sd_din),
	.wr         (sd_wr),      .bs   (sd_bs),   .rd  (sd_rd),  .ready (sd_ready), .refresh (sd_refresh),
	.cpsel (1'b0), .cpaddr (26'd0), .cpdin (16'd0), .cprd (), .cpreq (1'b0), .cpbusy ()
);

// SDRAM_CLK: same inverted DDR output as sdram.sv's, on the phase-steppable CLK_SDRAM.
altddio_out
#(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
)
sdramclk_ddr
(
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(CLK_SDRAM),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);

// =========================================================================
// DISPATCHER: shared pools + the DECO Cassette board
// =========================================================================
wire        tape_motor_on, hs_game_run;
wire signed [15:0] ay_left, ay_right;
wire [23:0] rgb_core;
wire        video_hblank_d, video_vblank_d, video_hsync_d, video_vsync_d;
wire [7:0]  core_r = rgb_core[23:16];
wire [7:0]  core_g = rgb_core[15:8];
wire [7:0]  core_b = rgb_core[7:0];

decocassette_dispatcher dispatcher
(
    .clk_sys               (clk_sys),
    .reset                 (reset),
    .pause_cpu             (pause_cpu),
    .ce_hclk_raw           (ce_hclk_raw),
    .ce_hclk1_raw          (ce_hclk1_raw),
    .ce_hclk2_raw          (ce_hclk2_raw),
    .ce_hclk4_raw          (ce_hclk4_raw),
    .ce_audio_raw          (ce_audio_raw),
    .ce_tape_raw           (ce_tape_raw),
    .ce_pix                (ce_pix),
    .hs_pause              (hs_pause),
    .hs_address            (hs_address),
    .hs_data_in            (hs_data_in),
    .hs_write_enable       (hs_write_enable),
    .hs_data_out           (hs_data_out),
    .hs_game_run           (hs_game_run),
    .pl_restart            (pl_restart),
    .ioctl_download        (ioctl_download),
    .ioctl_wr              (ioctl_wr),
    .ioctl_addr            (ioctl_addr),
    .ioctl_dout            (ioctl_dout),
    .ioctl_index           (ioctl_index),
    .fl_status             (status[29:27]),
    .crt_flip              (status[12]),
    .joystick_0            (joystick_0),
    .joystick_1            (joystick_1),
    .joystick_r_analog_0   (joystick_r_analog_0),
    .joystick_r_analog_1   (joystick_r_analog_1),
    .ps2_key               (ps2_key),
    .kb_coin1              (kb_coin1),
    .kb_coin2              (kb_coin2),
    .kb_start1             (kb_start1),
    .kb_start2             (kb_start2),
    .sw2                   (sw[2]),
    .sw3                   (sw[3]),
    .dprom_q               (dprom_q_ddr),
    .dprom_addr            (dprom_addr),
    .tape_motor_on         (tape_motor_on),
    .ay_left               (ay_left),
    .ay_right              (ay_right),
    .rgb_core              (rgb_core),
    .video_hblank_d        (video_hblank_d),
    .video_vblank_d        (video_vblank_d),
    .video_hsync_d         (video_hsync_d),
    .video_vsync_d         (video_vsync_d)
);

// =========================================================================
// PAUSE + OUTPUT
// =========================================================================
// pause_cpu declared up at the clock-enable gating; driven here by pause_inst.
wire [23:0] rgb_pause;
wire        m_pause = joystick_0[9] | joystick_1[9];   // dedicated Pause button (conf_str J1 bit 9)

pause #(8,8,8,24) pause_inst (
	.clk_sys       (clk_sys),
	.reset         (pause_reset),   // excl. ioctl_download → pause works during the cassette load
	.OSD_STATUS    (OSD_STATUS),
	.user_button   (m_pause),
	.pause_request (hs_pause),
	.options       (~status[26:25]),  // [0]=pause when OSD open; [1]=dim video after 10s
	.r             (core_r),
	.g             (core_g),
	.b             (core_b),
	.pause_cpu     (pause_cpu),
	.rgb_out       (rgb_pause)
);

// =========================================================================
// Hiscore: config = MRA index 3, dump = index 4; RAM through the CPU bus (decocass.v hs_*).
// The cassette load writes RAM $0000-$5FFF, so a restore before the game runs gets overwritten.
// hiscore.v arms its restore on the falling edge of its reset, so hold that reset until the BIOS hands over to
// the game: the first opcode fetch below $F000 (cflyball trace: JMP $F146 -> $0503 after the load + rewind).
// =========================================================================
wire hs_reset = reset | ~hs_game_run;
// hiscore.v extracts on every OSD open, even while held in reset. During the (minutes-long)
// load that copied mid-load RAM over the downloaded scores and autosaved it.
// So the OSD only reaches it once the game runs, 2 clocks late so its reset release (restore pending) comes first.
reg [1:0] hs_game_run_d = 2'b00;
always @(posedge clk_sys) hs_game_run_d <= {hs_game_run_d[0], hs_game_run};

hiscore #(
	.HS_ADDRESSWIDTH(16),
	.CFG_ADDRESSWIDTH(4),
	.CFG_LENGTHWIDTH(2)
) hi (
	.clk              (clk_sys),
	.paused           (pause_cpu),
	.reset            (hs_reset),
	.autosave         (status[24]),
	.ioctl_upload     (ioctl_upload),
	.ioctl_upload_req (ioctl_upload_req),
	.ioctl_download   (ioctl_download),
	.ioctl_wr         (ioctl_wr),
	.ioctl_addr       (ioctl_addr),
	.ioctl_index      (ioctl_index),
	.OSD_STATUS       (OSD_STATUS & hs_game_run_d[1]),
	.data_from_hps    (ioctl_dout),
	.data_from_ram    (hs_data_out),
	.ram_address      (hs_address),
	.data_to_hps      (ioctl_din),
	.data_to_ram      (hs_data_in),
	.ram_write        (hs_write_enable),
	.ram_intent_read  (),
	.ram_intent_write (),
	.pause_cpu        (hs_pause),
	.configured       ()
);

// =========================================================================
// VIDEO OUTPUT
// =========================================================================
wire no_rotate  = status[2] | direct_video;
wire rotate_ccw = 1'b1;  // ROT270 = CCW for portrait DECO Cassette
wire flip       = 1'b0;      // HDMI flip removed: Flip Screen (status[12]) is the board's CRT Flip

screen_rotate screen_rotate (.*);

arcade_video #(256,24,1) arcade_video (
	.*,
	.clk_video (clk_vid),
	.RGB_in    (rgb_pause),
	.ce_pix    (ce_pix),
	// pipeline-delayed blank / sync (matched to the RGB path)
	.HBlank    (video_hblank_d),
	.VBlank    (video_vblank_d),
	.HSync     (video_hsync_d),
	.VSync     (video_vsync_d),
	.fx        (status[17:15])
);

assign CLK_VIDEO = clk_vid;

// =========================================================================
// AUDIO OUTPUT
// =========================================================================
assign AUDIO_L = ay_left;
assign AUDIO_R = ay_right;
assign AUDIO_S = 1'b1;

// =========================================================================
// LED STATUS
// =========================================================================
// LED_USER = tape-motor activity indicator. tape_motor_on is
// asserted whenever MCU commands FWD or REW. Visible signal of whether the
// MCU/tape interface is alive without staring at the screen.
assign LED_USER  = tape_motor_on;

endmodule
