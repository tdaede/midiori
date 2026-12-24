`default_nettype none

module mercury(input wire clk10,
               input wire rst10_n,
               input wire clk24,
               input wire rst24_n,
               // Register interface
               input wire write_pulse,
               input wire lds,
               input wire uds,
               input wire [7:1] addr,
               input wire [15:0] wdata,
               output wire [15:0] rdata,
               // DMA interface
               output wire exreq_n,
               input wire exack_n,
               output wire expcl_n,
               // Audio interface
               output wire [15:0] audio_l,
               output wire [15:0] audio_r);

  // TODO: extremely paranoid CDC, can probably get away with something smaller
  wire we_early;
  toggle_sync we_sync (.clksrc(clk10),
                       .clkdst(clk24),
                       .rstsrc_n(rst10_n),
                       .d(write_pulse),
                       .q(we_early));
  wire we;
  dff we_ff(.clk(clk24),
            .rst_n(rst24_n),
            .en(1'b1),
            .d(we_early),
            .q(we));

  // sample the strobes when it's safe to do so
  wire [1:0] ds_early = {uds, lds};
  wire [1:0] ds;
  dff #(2) ds_ff(.clk(clk24),
                 .rst_n(rst24_n),
                 .en(we_early),
                 .d(ds_early),
                 .q(ds));

  wire lwe = ds[0] & we;
  wire uwe = ds[1] & we;

  wire sel_8x = addr[7:4] == 4'h8;
  wire sel_9x = addr[7:4] == 4'h9;
  wire sel_Ax = addr[7:4] == 4'hA;

  wire pcm_we = sel_8x & we;
  wire pcml_we, pcmr_we; // need mono bit from later

  // writable at $ECC080
  // TODO: are the PCM register halves indepenently writable?
  wire [15:0] pcml, pcmr;
  dff #(16)
  pcml_ff(.clk(clk24),
          .rst_n(rst24_n),
          .en(pcml_we),
          .d(wdata),
          .q(pcml));
  dff #(16)
  pcmr_ff(.clk(clk24),
          .rst_n(rst24_n),
          .en(pcmr_we),
          .d(wdata),
          .q(pcmr));

  // stage pcml so we update with pcmr to prevent tearing
  wire [15:0] pcml_buf;
  dff #(16)
  pcml_buf_ff(.clk(clk24),
          .rst_n(rst24_n),
          .en(pcmr_we),
          .d(pcml),
          .q(pcml_buf));
  assign audio_l = pcml_buf;
  assign audio_r = pcmr;

  // TODO: are the upper 2 bits of $ECC090 readable/writable?
  // TODO: TERR technically writable
  // writable bits of $ECC090
  wire [1:0] pcs_mode;
  dff #(2)
  pcs_mode_dff(.clk(clk24),
               .rst_n(rst24_n),
               .en(sel_9x & uwe),
               .d(wdata[9:8]),
               .q(pcs_mode));

  // $ECC091
  wire [7:0] cmd;
  // initialize clksel to something valid
  dff #(.WIDTH(8), .RST_VAL(8'b00_01_0000))
  cmd_dff(.clk(clk24),
          .rst_n(rst24_n),
          .en(sel_9x & lwe),
          .d(wdata[7:0]),
          .q(cmd));

  wire half_n = cmd[7];
  wire ctrl = cmd[6]; // unused on our card
  wire [1:0] clksel = cmd[5:4];
  wire rmix = cmd[3];
  wire lmix = cmd[2];
  wire stereo = cmd[1];
  wire out = cmd[0];
  wire mono = ~stereo;
  // TODO: this one is only for input mode?
  wire error = 1'b0;
  // TODO: what actually triggers an error condition?
  wire terr_n = 1'b1;

  logic req;
  logic pcs;

  assign pcml_we = pcm_we & (mono | pcs);
  assign pcmr_we = pcm_we & (mono | ~pcs);

  logic [2:0] in_freq;
  logic [9:0] divider;
  // need 2 req times for stereo
  // EXPCL is always 50% duty cycle over the whole period
  wire [9:0] pcs_set_time = divider;
  logic [9:0] pcs_clr_time;
  logic [9:0] req1_set_time;
  logic [9:0] req1_clr_time;
  logic [9:0] req0_set_time;
  logic [9:0] req0_clr_time;

  // many thanks to Makoto Kamada for deciphering the timing of the ABEL source
  // we drive PCS combinationally so it does not get a -1
  always_comb begin
    case(clksel)
      2'b00: begin // illegal
        in_freq = '1;
        divider = '1;
        req0_set_time = '1;
        req0_clr_time = '1;
        pcs_clr_time = '1;
        req1_set_time = '1;
        req1_clr_time = '1;
      end
      2'b01: begin // 32KHz
        in_freq = 3'b011;
        divider = 10'd768 - 10'd1;
        req0_clr_time = 284 - 10'd1;
        req1_set_time = 380 - 10'd1;
        pcs_clr_time = 384 - 1'd1;
        req1_clr_time = 668 - 10'd1;
        req0_set_time = 764 - 10'd1;
      end
      2'b10: begin // 44.1KHz
        in_freq = 3'b101;
        // TODO: inexact, add fractional bits
        divider = 10'd557 - 10'd1;
        req0_clr_time = 206 - 10'd1;
        req1_set_time = 276 - 10'd1;
        pcs_clr_time = 300 - 1'd1;
        req1_clr_time = 485 - 10'd1;
        req0_set_time = 554 - 10'd1;
      end
      2'b11: begin // 48KHz
        in_freq = 3'b110;
        divider = 10'd512 - 10'd1;
        req0_clr_time = 189 - 10'd1;
        req1_set_time = 253 - 10'd1;
        pcs_clr_time = 256 - 1'd1;
        req1_clr_time = 443 - 10'd1;
        req0_set_time = 509 - 10'd1;
      end
    endcase
    if(error) in_freq = 3'b111;
  end

  wire [3:0] stat_high = {half_n, ctrl, clksel};
  wire [3:0] stat_low_9X = {in_freq, error};
  wire [3:0] stat_low_AX = {rmix, lmix, stereo, out};
  wire [3:0] stat_low = sel_Ax ? stat_low_AX : stat_low_9X;

  // Need bus sync copy of pcs/req. The rest are only written by CPU, so safe.
  // TODO: really want to snapshot on read instead of this
  wire pcs10_n;
  sync pcs_sync(.clk(clk10), .d(~pcs), .q(pcs10_n));
  wire req10_n;
  sync req_sync(.clk(clk10), .d(~req), .q(req10_n));

  // register reads
  // TODO: Does the top half respond to address changes?
  assign rdata[15:8] = {3'b000, terr_n, pcs10_n, req10_n, pcs_mode};
  assign rdata[7:0] = {stat_high, stat_low};

  wire [9:0] divcnt;
  wire divcnt_wrap = divcnt >= divider;
  wire [9:0] nxt_divcnt = divcnt_wrap ? '0 : (divcnt + 10'd1);

  // div by 2 for the divider count, used as enable for half frequency mode
  wire half_toggle;
  dff halfen_ff(.clk(clk24),
                .rst_n(rst24_n),
                .en(1'b1),
                .d(~half_toggle),
                .q(half_toggle));

  // when not in half mode, we always enable the counter
  wire divcnt_en = half_n | half_toggle;
  // Clock divider replaces the 3 muxable clocks in the original design
  dff #(10)
  divcnt_ff(.clk(clk24),
            .rst_n(rst24_n),
            .en(divcnt_en),
            .d(nxt_divcnt),
            .q(divcnt));

  wire dma_mask = pcs_mode == '0;
  wire exack_neg = pcs_mode[0];

  wire exack24;
  sync exack_sync(.clk(clk24), .d(~exack_n), .q(exack24));

  // only req1 counts in mono mode
  wire set_req = (stereo && divcnt == req0_set_time) || divcnt == req1_set_time;
  wire clr_req = (stereo && divcnt == req1_clr_time) || divcnt == req1_clr_time;
  always_ff @(posedge clk24) begin
    if(~rst24_n) begin
      req <= 1'b0;
      pcs <= 1'b0;
    end else begin
      // TODO: does assert or deassert dominate?
      if(set_req) req <= 1'b1;
      if((exack24 & exack_neg) | clr_req) req <= 1'b0;

      if(divcnt == pcs_set_time) pcs <= 1'b1;
      if(divcnt == pcs_clr_time) pcs <= 1'b0;
    end
  end

  assign exreq_n = ~req | dma_mask;
  assign expcl_n = ~pcs | dma_mask;

endmodule

`default_nettype wire
