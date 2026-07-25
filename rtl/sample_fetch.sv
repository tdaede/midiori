`default_nettype none

module sample_fetch
  #(parameter LOGDEPTH=4)
  (input wire clk10,
   input wire clk24,
   input wire rst10_n,
   input wire rst24_n,
   input wire [23:1] cmd_addr,
   input wire [22:0] cmd_len,
   input wire [15:0] cmd_rate,
   input wire cmd_8bit,
   input wire cmd_unsigned,
   input wire cmd_clr,
   input wire cmd_vld,
   input wire biu_ack,
   input wire [15:0] biu_data,
   input wire biu_data_vld,
   output wire [31:0] audio_l,
   output wire [31:0] audio_r,
   output wire [23:1] biu_fetch_addr,
   output wire biu_addr_vld,
   output wire biu_critical,
   output wire cmd_done);

  // current command state
  logic [23:1] fetch_addr;
  logic [22:0] fetch_len;
  logic        fmt_8bit;
  logic        fmt_unsigned;
  logic        lowbyte; // current half of 16-bit word in 8-bit mode

  logic [15:0] period;

  assign biu_fetch_addr = fetch_addr;

  // sample update rate
  wire sam_en;
  sample_timer #(.WIDTH(16))
  sample_timer(.clk(clk24),
               .rst_n(rst24_n),
               .en(1'b1), // TODO: do we ever want to stop ticking?
               .period(period),
               .pulse(sam_en));

  wire fifo_full, fifo_empty;
  // pop from the FIFO if we're in 16-bit mode, or if we just consumed the low
  // byte of the current word in 8-bit mode
  wire want_sam = sam_en && (!fmt_8bit || lowbyte);
  wire fifo_pop = want_sam && !fifo_empty;

  // TODO: might be able to get rid of this with a FIFO redesign
  logic [LOGDEPTH:0] credits;
  wire cmd_clr_vld = cmd_vld & cmd_clr;
  // can be held multiple cycles without issue
  wire fifo_clr;
  sync fifo_clr_sync(.clk(clk24),
                     .d(cmd_clr_vld),
                     .q(fifo_clr));

  // slow->fast, needs to be a 1-cycle pulse
  // don't need a toggle synchronizer for this case
  wire fifo_push, fifo_push_hold;
  sync fifo_push_sync(.clk(clk24),
                      .d(biu_data_vld),
                      .q(fifo_push_hold));
  edge_detector fifo_push_gen(.clk(clk24),
                              .d(fifo_push_hold),
                              .q(fifo_push));
  // same but for cmd_vld
  wire cmd_vld_hold, cmd_vld24;
  sync cmd_vld24_sync(.clk(clk24),
                      .d(cmd_vld),
                      .q(cmd_vld_hold));
  edge_detector cmd_vld24_gen(.clk(clk24),
                              .d(cmd_vld_hold),
                              .q(cmd_vld24));

  // 24MHz only needs to tell 10MHz when it popped a sample
  // fast->slow, needs to be a 1-cycle pulse
  wire fifo_pop10;
  toggle_sync fifo_pop_sync(.clksrc(clk24),
                            .clkdst(clk10),
                            .rstsrc_n(rst24_n),
                            .d(fifo_pop),
                            .q(fifo_pop10));

  // multicycle
  wire fifo_empty10;
  sync fifo_empty_sync(.clk(clk10),
                       .d(fifo_empty),
                       .q(fifo_empty10));

  always @(posedge clk10) begin
`ifdef ASSERTIONS
    assert(!tb.exreset_n || credits <= 2**LOGDEPTH)
      else $fatal;
`endif
    if(!rst10_n) begin
      credits <= 2**LOGDEPTH;
    end else begin
      if(cmd_clr_vld) begin
        // A pop could occur on the same cycle as the CPU tries to clear
        // the FIFO, so we need to ensure the clear takes priority.
        // A push cannot appear during a clear because the CPU is off the
        // bus during BIU activity.
        credits <= 2**LOGDEPTH;
      end else begin
        if(biu_ack && !fifo_pop10) begin
          credits <= credits - LOGDEPTH'(1);
        end else if(!biu_ack && fifo_pop10) begin
          credits <= credits + LOGDEPTH'(1);
        end
      end
    end
  end

  assign cmd_done = ~|fetch_len & fifo_empty10;
  assign biu_addr_vld = |fetch_len & |credits;
  // alert the BIU that we are halfway through our sample buffer
  assign biu_critical = |fetch_len && credits >= 2**(LOGDEPTH-1);

  wire [15:0] fifo_q;

  fifo #(.LOGDEPTH(LOGDEPTH), .WIDTH(16))
  fifo (.clk(clk24), .rst_n(rst24_n),
        .full(fifo_full), .empty(fifo_empty),
        .we(fifo_push), .re(fifo_pop),
        .clr(fifo_clr),
        .d(biu_data), .q(fifo_q));

  // In 8-bit mode, we need to store which half of the sample we're reading
  // TODO: deal with FIFO starvation case
  wire lowbyte_dff_en = cmd_vld24 | (want_sam && !fifo_empty);
  wire next_lowbyte_dff = cmd_vld24 | ~lowbyte;
  dff #(.RST_VAL(1'b1))
  lowbyte_dff(.clk(clk24),
              .rst_n(rst24_n),
              .en(lowbyte_dff_en),
              .d(next_lowbyte_dff),
              .q(lowbyte));

  // 24MHz state
  // 10MHz side should be held for a while
  dff #(16)
  period_dff(.clk(clk24),
              .rst_n(rst24_n),
              .en(cmd_vld24),
              .d(cmd_rate),
              .q(period));

  dff fmt_8bit_dff(.clk(clk24),
                   .rst_n(rst24_n),
                   .en(cmd_vld24),
                   .d(cmd_8bit),
                   .q(fmt_8bit));

  dff fmt_unsigned_dff(.clk(clk24),
                       .rst_n(rst24_n),
                       .en(cmd_vld24),
                       .d(cmd_unsigned),
                       .q(fmt_unsigned));


  // delay the enable pulse by a cycle so the data is valid
  wire latch_new;
  dff fifo_vld_dff(.clk(clk24),
                   .rst_n(rst24_n),
                   .en(1'b1),
                   .d(fifo_pop),
                   .q(latch_new));

  logic [15:0] audio_buf, nxt_samp;
  wire [7:0] samp8 = (lowbyte) ? fifo_q[7:0] : fifo_q[15:8];
  wire [15:0] samp_ext = (fmt_8bit) ? {samp8, 8'h00} : fifo_q;
  wire [15:0] samp_next = {(samp_ext[15] ^ fmt_unsigned), samp_ext[14:0]};

  always @(posedge clk24) begin
    if(!rst24_n) begin
      audio_buf <= '0;
    end else begin
      if(latch_new) audio_buf <= samp_next;
    end
  end

  // TODO: panning
  assign audio_l = {audio_buf, 16'h0};
  assign audio_r = {audio_buf, 16'h0};

  always @(posedge clk10) begin
    if(!rst10_n) begin
      // clearing addr not strictly necessary, but good hygiene
      fetch_addr <= '0;
      fetch_len <= '0;
    end else begin
      if(cmd_vld) begin
        if(cmd_clr) begin
          fetch_len <= '0;
        end else begin
          fetch_addr <= cmd_addr;
          fetch_len <= cmd_len;
        end
      end else if(biu_ack) begin
        // check if BIU accepted our fetch request
        // this cannot happen when a clear is issued since only one device may
        // own the bus at any given time.
        fetch_addr <= fetch_addr + 23'd1;
        fetch_len <= fetch_len - 22'd1;
      end
    end
  end
endmodule

`default_nettype wire
