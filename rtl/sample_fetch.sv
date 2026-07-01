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

  // TODO: if we know the frontend is slow enough, we can avoid this staging
  // buffer since we can fetch from the upstream copy. We could even handshake
  // if we're feeling spicy.
  logic [15:0] period10;

  assign biu_fetch_addr = fetch_addr;

  // TODO: move to ports
  // localparam bit [15:0] RATE_16KHZ = 24576000/16000;
  logic [15:0] period24;
  wire sam_en10, sam_en24;

  wire period_update24;
  sync period_update_sync(.clk(clk24), .d(cmd_vld), .q(period_update24));
  dff #(.WIDTH(16))
  period24_reg(.clk(clk24), .rst_n(rst24_n),
               .en(period_update24), .d(period10), .q(period24));

  // sample update rate
  sample_timer #(.WIDTH(16))
  sample_timer(.clk(clk24),
               .rst_n(rst24_n),
               .en(1'b1), // TODO: maybe stop fetching on empty? IDK
               .period(period24),
               .pulse(sam_en24));
  // synchronize the sample enable pulse
  toggle_sync timer_sync(.clksrc(clk24),
                         .clkdst(clk10),
                         .rstsrc_n(rst24_n),
                         .d(sam_en24),
                         .q(sam_en10));


  wire fifo_full, fifo_empty;
  // pop from the FIFO if we're in 16-bit mode, or if we just consumed the low
  // byte of the current word in 8-bit mode
  wire fifo_pop = sam_en10 && (!fmt_8bit || lowbyte) && !fifo_empty;

  // TODO: might be able to get rid of this with a FIFO redesign
  logic [LOGDEPTH:0] credits;
  wire fifo_clr = cmd_vld & cmd_clr;
  always @(posedge clk10) begin
`ifdef ASSERTIONS
    assert(!tb.exreset_n || credits <= 2**LOGDEPTH)
      else $fatal;
`endif
    if(!rst10_n) begin
      credits <= 2**LOGDEPTH;
    end else begin
      if(fifo_clr) begin
        // A pop could occur on the same cycle as the CPU tries to clear
        // the FIFO, so we need to ensure the clear takes priority.
        // A push cannot appear during a clear because the CPU is off the
        // bus during BIU activity.
        credits <= 2**LOGDEPTH;
      end else begin
        if(biu_ack && !fifo_pop) begin
          credits <= credits - LOGDEPTH'(1);
        end else if(!biu_ack && fifo_pop) begin
          credits <= credits + LOGDEPTH'(1);
        end
      end
    end
  end

  assign cmd_done = !fetch_len && fifo_empty;
  assign biu_addr_vld = fetch_len && credits;
  // alert the BIU that we are halfway through our sample buffer
  assign biu_critical = fetch_len && credits >= 2**(LOGDEPTH-1);

  wire [15:0] fifo_q;

  // the FIFO is fully synchronous and we just CDC the req/ack signals
  // Given the slow rate at which samples are drained from the FIFO and lack
  // of cycle-level latency requirements, this may actually end up preferrable
  // to using a real async FIFO. Keeping all the counters in one clock domain
  // makes reasoning about them simpler.
  fifo #(.LOGDEPTH(LOGDEPTH), .WIDTH(16))
  fifo (.clk(clk10), .rst_n(rst10_n),
        .full(fifo_full), .empty(fifo_empty),
        .we(biu_data_vld), .re(fifo_pop),
        .clr(fifo_clr),
        .d(biu_data), .q(fifo_q));

  // in 8-bit mode, we need to store which half of the sample we're reading
  // This will have toggled (and be stable) by the time the 24MHz domain
  // sees it.
  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      lowbyte <= 1'b1;
    end else begin
      if(cmd_vld) begin
        // new command resets the sample half
        lowbyte <= 1'b1;
      end
      else if(sam_en10) begin
        // sample half toggles on every output latch
        lowbyte <= ~lowbyte;
      end
    end
  end

  // syncronize the valid signal so we only latch valid samples
  // We use a 3-stage synchronizer to allow a cycle for the sample to
  // latch in the FIFO output
  wire latch_new24;
  sync #(.N(3))
  fifo_vld_sync(.clk(clk24), .d(sam_en10), .q(latch_new24));

  logic [15:0] audio_buf, nxt_samp;
  wire [7:0] samp8 = (lowbyte) ? fifo_q[7:0] : fifo_q[15:8];
  wire [15:0] samp_ext = (fmt_8bit) ? {samp8, 8'h00} : fifo_q;
  wire [15:0] samp_next = {(samp_ext[15] ^ fmt_unsigned), samp_ext[14:0]};

  always @(posedge clk24) begin
    if(!rst24_n) begin
      audio_buf <= '0;
    end else begin
      // samp_next in 10MHz domain but valid CDCed several cycles to ensure
      // it's stable
      if(latch_new24) audio_buf <= samp_next;
    end
  end

  // TODO: panning
  assign audio_l = {audio_buf, {16{audio_buf[0]}}};
  assign audio_r = {audio_buf, {16{audio_buf[0]}}};

  // logic runs in clk10 since it doesn't need to be fast and minimizes CDC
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
          period10 <= cmd_rate;
          fmt_8bit <= cmd_8bit;
          fmt_unsigned <= cmd_unsigned;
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
